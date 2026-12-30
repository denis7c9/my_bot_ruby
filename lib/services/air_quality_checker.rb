# frozen_string_literal: true

require 'time'
require_relative 'state_manager'
require_relative '../utils/logger'

# Sends daily and on-demand Yekaterinburg air quality summaries to Telegram.
class AirQualityChecker
  DEFAULT_NOTIFICATION_TIMES = %w[11:30 16:30].freeze
  LAST_SENT_KEY = 'air_quality_last_sent'
  PAGE_URL = 'https://www.iqair.com/ru/air-quality/russia/sverdlovsk/yekaterinburg'
  TIME_FORMAT = /\A(?:[01]\d|2[0-3]):[0-5]\d\z/

  POLLUTANT_LABELS = {
    'p2' => 'PM2.5',
    'p1' => 'PM10',
    'o3' => 'O₃',
    'n2' => 'NO₂',
    's2' => 'SO₂',
    'co' => 'CO'
  }.freeze

  def self.parse_times(raw)
    return DEFAULT_NOTIFICATION_TIMES if raw.nil? || raw.strip.empty?

    parsed = raw.split(',').map(&:strip).select { |value| value.match?(TIME_FORMAT) }.uniq
    parsed.empty? ? DEFAULT_NOTIFICATION_TIMES : parsed
  end

  def initialize(iqair_client, telegram_bot, notification_times: DEFAULT_NOTIFICATION_TIMES,
                 state_manager: StateManager.new)
    @iqair_client = iqair_client
    @telegram_bot = telegram_bot
    @notification_times = notification_times
    @state_manager = state_manager
  end

  def check_air_quality(now: Time.now)
    return unless @iqair_client.configured?
    return unless @notification_times.include?(now.strftime('%H:%M'))

    slot = now.strftime('%Y-%m-%d %H:%M')
    return if @state_manager.read(LAST_SENT_KEY) == slot

    reading = @iqair_client.fetch_reading
    return Utils.log 'air quality data unavailable' unless reading

    sent = @telegram_bot.send_message(format_message(reading))
    @state_manager.write(LAST_SENT_KEY, slot) if sent
    sent
  end

  def send_now
    unless @iqair_client.configured?
      return @telegram_bot.send_message('IQAir API ключ не задан (IQAIR_API_KEY).')
    end

    reading = @iqair_client.fetch_reading
    unless reading
      return @telegram_bot.send_message('Не удалось получить данные о качестве воздуха.')
    end

    @telegram_bot.send_message(format_message(reading))
  end

  def format_message(reading)
    emoji, label = aqi_level(reading.aqius)
    lines = [
      "#{emoji} <b>Качество воздуха в Екатеринбурге</b>",
      "AQI (US): <b>#{reading.aqius}</b> — #{label}"
    ]

    pollutant = pollutant_label(reading.main_pollutant)
    lines << "Основной загрязнитель: #{pollutant}" if pollutant

    weather = format_weather(reading)
    lines << "Погода: #{weather}" if weather

    lines << footer_line(reading.timestamp)
    lines.join("\n")
  end

  private

  def aqi_level(aqius)
    case aqius
    when ..50 then ['🟢', 'Хорошее']
    when 51..100 then ['🟡', 'Умеренное']
    when 101..150 then ['🟠', 'Вредно для чувствительных групп']
    when 151..200 then ['🔴', 'Вредно']
    when 201..300 then ['🟣', 'Очень вредно']
    else ['🟤', 'Опасно']
    end
  end

  def pollutant_label(code)
    return nil if code.nil? || code.to_s.strip.empty?

    normalized = code.to_s.strip.downcase
    POLLUTANT_LABELS.fetch(normalized, escape_html(normalized.upcase))
  end

  def format_weather(reading)
    parts = []
    parts << "#{reading.temperature}°C" if reading.temperature.is_a?(Numeric)
    parts << "влажность #{reading.humidity}%" if reading.humidity.is_a?(Numeric)
    parts << "ветер #{reading.wind_speed} м/с" if reading.wind_speed.is_a?(Numeric)
    parts.empty? ? nil : parts.join(', ')
  end

  def footer_line(timestamp)
    link = "<a href=\"#{PAGE_URL}\">IQAir</a>"
    formatted_time = format_timestamp(timestamp)
    formatted_time ? "Обновлено: #{formatted_time} · #{link}" : link
  end

  def format_timestamp(timestamp)
    return nil if timestamp.nil? || timestamp.to_s.strip.empty?

    Time.iso8601(timestamp).localtime.strftime('%d.%m %H:%M')
  rescue ArgumentError
    nil
  end

  def escape_html(value)
    value.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
  end
end
