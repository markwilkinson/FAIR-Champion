require 'uri'

module Champion
  # Tracks, and optionally caps, how many test calls Champion has in flight to
  # any one test host, in total, across all requests (the per-assessment cap in
  # Core::PER_HOST_TEST_CONCURRENCY only limits each assessment run on its own,
  # so N simultaneous assessments mean up to 3N simultaneous calls).
  #
  # Two modes (CHAMPION_TEST_LIMIT_MODE):
  # - "log" (default): never waits or fails. Logs a `[test-host-load]` line
  #   whenever a call starts above the threshold, and whenever a host reaches a
  #   new peak — to learn the real load before deciding whether to cap at all.
  # - "enforce": at most max_per_host calls run at once per host; a call waits
  #   for a free slot for at most wait_seconds, then gives up with Busy.
  #
  # The threshold is CHAMPION_MAX_CONCURRENT_TESTS_PER_HOST (default 4; a test
  # server has only a few request slots — tests.ostrails.eu: 2 Puma workers x
  # 3 threads). Counts are per Champion process (it runs as one) and per URL
  # host: an endpoint reached through a redirector (e.g. w3id.org) counts
  # against the redirector's host, not the final one.
  module TestHostLimiter
    # No slot for the host became free within wait_seconds.
    class Busy < StandardError
      attr_reader :host

      def initialize(host, max, waited)
        @host = host
        super("Champion limits its simultaneous calls to each test server; all #{max} slots for " \
              "#{host} stayed busy for #{waited.round}s. Please try again later.")
      end
    end

    @lock = Mutex.new
    @freed = ConditionVariable.new
    @in_flight = Hash.new(0)
    @peak = Hash.new(0)

    class << self
      attr_writer :max_per_host, :wait_seconds, :mode

      # "log" (default) or "enforce"
      def mode
        (@mode || ENV.fetch('CHAMPION_TEST_LIMIT_MODE', 'log')).to_s.strip.downcase
      end

      def enforcing?
        mode == 'enforce'
      end

      def max_per_host
        @max_per_host || Integer(ENV.fetch('CHAMPION_MAX_CONCURRENT_TESTS_PER_HOST', 4))
      end

      def wait_seconds
        @wait_seconds || Float(ENV.fetch('CHAMPION_TEST_SLOT_WAIT_SECONDS', 60))
      end

      # Runs the block as one of url's host's in-flight calls.
      # @raise [Busy] only when enforcing, if no slot frees up within wait_seconds
      def with_slot(url)
        host = host_of(url)
        enforcing? ? acquire(host) : track(host)
        begin
          yield
        ensure
          release(host)
        end
      end

      # @return [Integer] calls currently in flight to url's host
      def in_flight(url)
        host = host_of(url)
        @lock.synchronize { @in_flight[host] }
      end

      # @return [Integer] the most calls seen in flight at once to url's host
      def peak(url)
        host = host_of(url)
        @lock.synchronize { @peak[host] }
      end

      # Test support: forget all counts and configured overrides.
      def reset!
        @lock.synchronize do
          @in_flight.clear
          @peak.clear
        end
        @max_per_host = nil
        @wait_seconds = nil
        @mode = nil
      end

      private

      # Log mode: count the call and report, never wait or fail.
      def track(host)
        @lock.synchronize do
          @in_flight[host] += 1
          count = @in_flight[host]
          new_peak = count > @peak[host]
          @peak[host] = count if new_peak
          if new_peak || count > max_per_host
            warn "[test-host-load] host=#{host} in_flight=#{count} threshold=#{max_per_host} " \
                 "peak=#{@peak[host]}#{' new_peak' if new_peak} mode=log"
          end
        end
      end

      def host_of(url)
        URI(url.to_s).host.to_s.downcase
      rescue URI::InvalidURIError, ArgumentError
        url.to_s
      end

      def acquire(host)
        started = monotonic
        @lock.synchronize do
          while @in_flight[host] >= max_per_host
            remaining = wait_seconds - (monotonic - started)
            raise Busy.new(host, max_per_host, monotonic - started) if remaining <= 0

            @freed.wait(@lock, remaining)
          end
          @in_flight[host] += 1
          @peak[host] = @in_flight[host] if @in_flight[host] > @peak[host]
        end
      end

      def release(host)
        @lock.synchronize do
          @in_flight[host] -= 1
          @in_flight.delete(host) if @in_flight[host] <= 0
          @freed.broadcast
        end
      end

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
