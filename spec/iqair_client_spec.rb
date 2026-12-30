# frozen_string_literal: true

require 'rspec'
require_relative '../lib/services/iqair_client'

RSpec.describe IqairClient do
  let(:api_key) { 'test-secret-key' }
  let(:client) { described_class.new(api_key) }
  let(:success_body) do
    JSON.generate(
      status: 'success',
      data: {
        city: 'Yekaterinburg',
        state: 'Sverdlovsk',
        country: 'Russia',
        current: {
          weather: { ts: '2026-12-30T04:00:00.000Z', tp: -12, hu: 74, ws: 3.1 },
          pollution: { ts: '2026-12-30T04:00:00.000Z', aqius: 42, mainus: 'p2' }
        }
      }
    )
  end

  describe '#configured?' do
    it 'returns true when an API key is present' do
      expect(client.configured?).to be true
    end

    it 'returns false when API key is nil or blank' do
      expect(described_class.new(nil).configured?).to be false
      expect(described_class.new('   ').configured?).to be false
    end
  end

  describe '#fetch_reading' do
    it 'returns nil without making HTTP requests when not configured' do
      expect(Faraday).not_to receive(:get)
      expect(described_class.new('').fetch_reading).to be_nil
    end

    it 'requests Yekaterinburg data and parses the reading' do
      request = double('Faraday::Request', options: double('Options', open_timeout: nil, timeout: nil))
      allow(request.options).to receive(:open_timeout=)
      allow(request.options).to receive(:timeout=)
      expect(request).to receive(:params=).with(
        {
          city: 'Yekaterinburg',
          state: 'Sverdlovsk',
          country: 'Russia',
          key: api_key
        }
      )

      response = instance_double(Faraday::Response, success?: true, status: 200, body: success_body)
      expect(Faraday).to receive(:get).with(IqairClient::API_URL).and_yield(request).and_return(response)

      reading = client.fetch_reading
      expect(reading).to have_attributes(
        city: 'Yekaterinburg',
        aqius: 42,
        main_pollutant: 'p2',
        temperature: -12,
        humidity: 74,
        wind_speed: 3.1,
        timestamp: '2026-12-30T04:00:00.000Z'
      )
    end

    it 'returns nil on API error status and logs reason without API key' do
      body = JSON.generate(status: 'fail', data: { message: 'api_key_expired' })
      response = instance_double(Faraday::Response, success?: false, status: 403, body: body)
      allow(Faraday).to receive(:get).and_return(response)
      expect(Utils).to receive(:log) do |message|
        expect(message).to include('403')
        expect(message).to include('api_key_expired')
        expect(message).not_to include(api_key)
      end

      expect(client.fetch_reading).to be_nil
    end

    it 'returns nil on network error' do
      allow(Faraday).to receive(:get).and_raise(Faraday::TimeoutError.new('timeout'))
      expect(Utils).to receive(:log).with(/Faraday::TimeoutError/)
      expect(client.fetch_reading).to be_nil
    end

    it 'returns nil on invalid JSON' do
      response = instance_double(Faraday::Response, success?: true, status: 200, body: 'not json')
      allow(Faraday).to receive(:get).and_return(response)
      expect(Utils).to receive(:log).with(/JSON::ParserError/)
      expect(client.fetch_reading).to be_nil
    end
  end
end
