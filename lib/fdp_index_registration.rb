require 'json'
require_relative 'champion_http_client'
require_relative 'fdp_index'
require_relative '../app/controllers/configuration'

module Champion
  # Registers a record (a test's or an algorithm's DCAT) with the FDP Index and
  # reports what actually happened, so the person registering gets a real answer.
  #
  # FDP_INDEX_PROXY can name either kind of registration endpoint:
  # - synchronous (FDP-Index-Proxy): the POST response itself carries the outcome;
  # - asynchronous (Lean-FDP-Index, like the reference FDP Index's own ping): POST
  #   answers 204 at once and the record is checked in the background. Champion
  #   then polls the Index's GET /entries (accepted, with any warnings) and
  #   GET /failures (rejected, with the reason) for up to `poll_timeout` seconds.
  #   The Index's state is read before registering, so an existing entry that
  #   fails re-registration is not mistaken for a fresh success.
  module FDPIndexRegistration
    # outcome: :accepted, :accepted_with_warning, :rejected, or :unconfirmed (the
    # Index had not finished checking the record within poll_timeout seconds)
    Result = Struct.new(:outcome, :message, :warnings, keyword_init: true) do
      def success?
        %i[accepted accepted_with_warning].include?(outcome)
      end

      def to_h
        { outcome: outcome.to_s, message: message, warnings: warnings || [] }
      end
    end

    # http.rb wraps socket errors in HTTP::Error, but not always (and test doubles
    # raise the raw errors), so treat both as "the Index could not be reached".
    TRANSPORT_ERRORS = [::HTTP::Error, SystemCallError, SocketError, IOError].freeze

    ENTRIES_PAGE_SIZE = 500
    FAILURES_TO_READ = 100

    class << self
      attr_writer :poll_timeout, :poll_interval

      def poll_timeout
        @poll_timeout || 30
      end

      def poll_interval
        @poll_interval || 1.5
      end
    end

    # @param record_url [String] the URL the FDP Index should fetch the record from
    # @return [Result]
    # @raise [Champion::DownstreamServiceError] if the FDP Index cannot be reached
    def self.register(record_url)
      url = record_url.to_s.strip
      endpoint = Configuration.fdp_index_proxy
      before = snapshot(endpoint, url)
      response = Champion::HTTPClient.post(endpoint, json: { 'clientUrl' => url }, headers: { 'Accept' => 'application/json' })
      body = response.to_s
      return wait_for_outcome(endpoint, url, before) if response.code == 204

      if response.status.success?
        Result.new(outcome: :accepted, message: "Registered #{url} with the FDP Index. #{detail(body)}".strip, warnings: [])
      else
        Result.new(outcome: :rejected, message: "The FDP Index rejected #{url}: #{detail(body, response.status)}", warnings: [])
      end
    rescue *TRANSPORT_ERRORS => e
      raise Champion::DownstreamServiceError.new(service: Champion::FDPIndex::SERVICE_NAME,
                                                 service_endpoint: endpoint, detail: e.message)
    end

    def self.wait_for_outcome(endpoint, url, before)
      deadline = Time.now + poll_timeout
      loop do
        sleep poll_interval
        failure = new_failures(endpoint, url, before[:failure_dates]).first
        if failure
          return Result.new(outcome: :rejected, message: "The FDP Index rejected #{url}: #{failure['reason']}", warnings: [])
        end

        entry = find_entry(endpoint, url)
        return accepted(url, entry) if entry && entry['last_checked'] != before[:last_checked]
        break if Time.now >= deadline
      end
      Result.new(outcome: :unconfirmed, warnings: [],
                 message: "The FDP Index received #{url} but had not finished checking it after " \
                          "#{poll_timeout.round} seconds, so Champion cannot yet say whether it was accepted.")
    end
    private_class_method :wait_for_outcome

    def self.accepted(url, entry)
      warnings = Array(entry['warnings'])
      if warnings.empty?
        Result.new(outcome: :accepted, message: "Registered #{url} with the FDP Index.", warnings: [])
      else
        Result.new(outcome: :accepted_with_warning, warnings: warnings,
                   message: "Registered #{url} with the FDP Index, with #{warnings.size} warning(s).")
      end
    end
    private_class_method :accepted

    # The Index's view of this URL before registering. Empty when the endpoint does
    # not serve /entries and /failures (a synchronous proxy never needs them).
    def self.snapshot(endpoint, url)
      entry = find_entry(endpoint, url)
      { last_checked: entry && entry['last_checked'], failure_dates: failures_for(endpoint, url).map { |f| f['date'] } }
    end
    private_class_method :snapshot

    def self.new_failures(endpoint, url, known_dates)
      failures_for(endpoint, url).reject { |f| known_dates.include?(f['date']) }
    end
    private_class_method :new_failures

    def self.failures_for(endpoint, url)
      list = read_json("#{base(endpoint)}/failures?limit=#{FAILURES_TO_READ}")
      Array(list).select { |f| f.is_a?(Hash) && f['url'].to_s.strip == url }
    end
    private_class_method :failures_for

    # /entries can search only titles and descriptions, so page through the list
    # and match the registered URL exactly.
    def self.find_entry(endpoint, url)
      offset = 0
      loop do
        page = read_json("#{base(endpoint)}/entries?limit=#{ENTRIES_PAGE_SIZE}&offset=#{offset}")
        entries = page.is_a?(Hash) ? Array(page['entries']) : []
        found = entries.find { |e| e['url'].to_s.strip == url }
        return found if found

        offset += ENTRIES_PAGE_SIZE
        return nil if entries.size < ENTRIES_PAGE_SIZE || offset >= page['total'].to_i
      end
    end
    private_class_method :find_entry

    # nil for anything other than a 2xx JSON answer, or when the Index is unreachable
    def self.read_json(url)
      response = Champion::HTTPClient.get(url, headers: { 'Accept' => 'application/json' })
      response.status.success? ? JSON.parse(response.to_s) : nil
    rescue *TRANSPORT_ERRORS, JSON::ParserError
      nil
    end
    private_class_method :read_json

    def self.base(endpoint)
      endpoint.to_s.sub(%r{/+\z}, '')
    end
    private_class_method :base

    # The useful part of a registration response body (JSON "message"/"error", or the text).
    def self.detail(body, status = nil)
      parsed = JSON.parse(body)
      text = parsed.is_a?(Hash) ? (parsed['message'] || parsed['error'] || body) : body
      text.to_s.strip
    rescue JSON::ParserError
      text = body.to_s.strip
      text.empty? && status ? status.to_s : text
    end
    private_class_method :detail
  end
end
