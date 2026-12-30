# frozen_string_literal: true

require 'rspec'
require_relative '../lib/services/air_quality_checker'
require_relative '../lib/services/iqair_client'

RSpec.describe AirQualityChecker do
  let(:iqair_client) { instance_double(IqairClient, configured?: true) }
  let(:telegram_bot) { double('TelegramBot', send_message: true) }
  let(:state_manager) { instance_double(StateManager, read: nil, write: nil) }
  let(:checker) do
    described_class.new(iqair_client, telegram_bot, notification_times: %w[11:30 16:30], state_manager: state_manager)
  end
  let(:reading) do
    IqairClient::Reading.new(
      city: 'Yekaterinburg',
      aqius: 68,
      main_pollutant: 'p2',
      temperature: -10,
      humidity: 70,
      wind_speed: 2.5,
      timestamp: '2026-12-30T04:00:00.000Z'
    )
  end

  describe '.parse_times' do
    it 'defaults to 11:30 and 16:30 when blank or invalid' do
      expect(described_class.parse_times(nil)).to eq(%w[11:30 16:30])
      expect(described_class.parse_times('  ')).to eq(%w[11:30 16:30])
      expect(described_class.parse_times('25:00,bad')).to eq(%w[11:30 16:30])
    end

    it 'parses unique valid HH:MM entries' do
      expect(described_class.parse_times('09:00, 19:30, 09:00, invalid')).to eq(%w[09:00 19:30])
    end
  end

  describe '#check_air_quality' do
    let(:matching_time) { Time.new(2026, 12, 30, 11, 30, 0, '+05:00') }
    let(:second_matching_time) { Time.new(2026, 12, 30, 16, 30, 0, '+05:00') }

    it 'does nothing when client is not configured' do
      allow(iqair_client).to receive(:configured?).and_return(false)
      expect(iqair_client).not_to receive(:fetch_reading)
      expect(telegram_bot).not_to receive(:send_message)
      checker.check_air_quality(now: matching_time)
    end

    it 'does nothing outside scheduled time' do
      expect(iqair_client).not_to receive(:fetch_reading)
      checker.check_air_quality(now: Time.new(2026, 12, 30, 11, 31, 0, '+05:00'))
    end

    it 'does not send twice for the same slot' do
      allow(state_manager).to receive(:read).with(AirQualityChecker::LAST_SENT_KEY).and_return('2026-12-30 11:30')
      expect(iqair_client).not_to receive(:fetch_reading)
      expect(telegram_bot).not_to receive(:send_message)
      checker.check_air_quality(now: matching_time)
    end

    it 'sends formatted summary and records slot when delivery succeeds' do
      allow(iqair_client).to receive(:fetch_reading).and_return(reading)
      expect(telegram_bot).to receive(:send_message)
        .with(a_string_including('🟡', 'AQI (US): <b>68</b> — Умеренное', 'PM2.5', '-10°C', AirQualityChecker::PAGE_URL))
        .and_return(true)
      expect(state_manager).to receive(:write).with(AirQualityChecker::LAST_SENT_KEY, '2026-12-30 11:30')

      checker.check_air_quality(now: matching_time)
    end

    it 'also sends at the second daily slot (16:30)' do
      allow(state_manager).to receive(:read).with(AirQualityChecker::LAST_SENT_KEY).and_return('2026-12-30 11:30')
      allow(iqair_client).to receive(:fetch_reading).and_return(reading)
      expect(telegram_bot).to receive(:send_message).with(a_string_including('-10°C')).and_return(true)
      expect(state_manager).to receive(:write).with(AirQualityChecker::LAST_SENT_KEY, '2026-12-30 16:30')

      checker.check_air_quality(now: second_matching_time)
    end

    it 'does not record slot when telegram send fails' do
      allow(iqair_client).to receive(:fetch_reading).and_return(reading)
      allow(telegram_bot).to receive(:send_message).and_return(false)
      expect(state_manager).not_to receive(:write)

      checker.check_air_quality(now: matching_time)
    end

    it 'does not send or record slot when reading is unavailable' do
      allow(iqair_client).to receive(:fetch_reading).and_return(nil)
      expect(telegram_bot).not_to receive(:send_message)
      expect(state_manager).not_to receive(:write)
      allow(Utils).to receive(:log)

      checker.check_air_quality(now: matching_time)
    end
  end

  describe '#send_now' do
    it 'explains when API key is missing' do
      allow(iqair_client).to receive(:configured?).and_return(false)
      expect(telegram_bot).to receive(:send_message).with(/IQAIR_API_KEY/)
      checker.send_now
    end

    it 'reports fetch failure' do
      allow(iqair_client).to receive(:fetch_reading).and_return(nil)
      expect(telegram_bot).to receive(:send_message).with(/Не удалось получить/)
      checker.send_now
    end

    it 'sends formatted reading without touching schedule state' do
      allow(iqair_client).to receive(:fetch_reading).and_return(reading)
      expect(telegram_bot).to receive(:send_message).with(a_string_including('AQI (US): <b>68</b>'))
      expect(state_manager).not_to receive(:write)
      checker.send_now
    end
  end

  describe '#format_message' do
    it 'maps AQI bands to the expected indicators and labels' do
      {
        25 => ['🟢', 'Хорошее'],
        75 => ['🟡', 'Умеренное'],
        125 => ['🟠', 'Вредно для чувствительных групп'],
        175 => ['🔴', 'Вредно'],
        250 => ['🟣', 'Очень вредно'],
        350 => ['🟤', 'Опасно']
      }.each do |aqius, (emoji, label)|
        msg = checker.format_message(IqairClient::Reading.new(city: 'Yekaterinburg', aqius: aqius))
        expect(msg).to include(emoji, label)
      end
    end
  end
end
