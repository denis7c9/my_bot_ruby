# frozen_string_literal: true

require 'faraday'
require 'json'
require_relative '../utils/logger'

# Minimal client for the IQAir AirVisual v2 city endpoint.
class IqairClient
  API_URL = 'https://api.airvisual.com/v2/city'
  DEFAULT_CITY = 'Yekaterinburg'
  DEFAULT_STATE = 'Sverdlovsk'
  DEFAULT_COUNTRY = 'Russia'

  Reading = Struct.new(:city, :aqius, :main_pollutant, :temperature, :humidity, :wind_speed, :timestamp,
                       keyword_init: true)

  def initialize(api_key, city: DEFAULT_CITY, state: DEFAULT_STATE, country: DEFAULT_COUNTRY)
    @api_key = api_key&.strip
    @city = city
    @state = state
    @country = country
  end

  def configured?
    !@api_key.nil? && !@api_key.empty?
  end

  def fetch_reading
    return nil unless configured?

    response = Faraday.get(API_URL) do |req|
      req.options.open_timeout = 5
      req.options.timeout = 10
      req.params = { city: @city, state: @state, country: @country, key: @api_key }
    end

    parse_response(response)
  rescue Faraday::Error => e
    Utils.log "IQAir request failed (#{e.class})"
    nil
  rescue JSON::ParserError => e
    Utils.log "IQAir response parse failed (#{e.class})"
    nil
  end

  private

  def parse_response(response)
    payload = JSON.parse(response.body)
    unless response.success? && payload.is_a?(Hash) && payload['status'] == 'success'
      reason = payload.is_a?(Hash) ? payload.dig('data', 'message') || payload['status'] : nil
      Utils.log "IQAir request failed (HTTP #{response.status}#{reason ? ": #{reason}" : ''})"
      return nil
    end

    build_reading(payload['data'])
  end

  def build_reading(data)
    pollution = data.is_a?(Hash) ? data.dig('current', 'pollution') : nil
    aqius = pollution.is_a?(Hash) ? pollution['aqius'] : nil
    return nil unless aqius.is_a?(Numeric)

    weather = data.dig('current', 'weather') || {}
    Reading.new(
      city: data['city'] || @city,
      aqius: aqius.to_i,
      main_pollutant: pollution['mainus'],
      temperature: weather['tp'],
      humidity: weather['hu'],
      wind_speed: weather['ws'],
      timestamp: pollution['ts']
    )
  end
end
