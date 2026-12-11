# spec/test_host_limiter_spec.rb
require 'spec_helper'

# Champion's count (and optional cap) of simultaneous calls per test host,
# across all requests: log-only by default, enforcing only when configured.
RSpec.describe Champion::TestHostLimiter do
  before { described_class.reset! }
  after { described_class.reset! }

  let(:url) { 'https://tests.example.org/a' }

  # Runs count blocks in parallel, each a call to url's host held briefly.
  def run_parallel(count, hold: 0.05)
    threads = Array.new(count) { Thread.new { described_class.with_slot(url) { sleep hold } } }
    threads.each(&:join)
  end

  describe 'log mode (the default)' do
    it 'is the default' do
      expect(described_class.mode).to eq('log')
      expect(described_class).not_to be_enforcing
    end

    it 'never waits or fails, even far above the threshold, and records the peak' do
      described_class.max_per_host = 2
      described_class.wait_seconds = 0.1
      expect { run_parallel(8, hold: 0.2) }.not_to raise_error
      expect(described_class.peak(url)).to eq(8)
      expect(described_class.in_flight(url)).to eq(0)
    end

    it 'logs a [test-host-load] line above the threshold and at each new peak' do
      described_class.max_per_host = 1
      expect { run_parallel(3, hold: 0.2) }
        .to output(/\[test-host-load\] host=tests\.example\.org in_flight=\d threshold=1 peak=\d.* mode=log/).to_stderr
    end

    it 'stays quiet below the threshold once the peak is known' do
      described_class.max_per_host = 4
      described_class.with_slot(url) { nil } # first call: new peak 1, logged
      expect { described_class.with_slot(url) { nil } }.not_to output.to_stderr
    end
  end

  describe 'enforce mode' do
    before { described_class.mode = 'enforce' }

    it 'never lets more than max_per_host calls to one host run at once' do
      described_class.max_per_host = 2
      run_parallel(8)
      expect(described_class.peak(url)).to eq(2)
      expect(described_class.in_flight(url)).to eq(0)
    end

    it 'counts each host separately' do
      described_class.max_per_host = 1
      described_class.wait_seconds = 0.2
      described_class.with_slot('https://one.example.org/x') do
        expect { described_class.with_slot('https://two.example.org/y') { :ran } }.not_to raise_error
      end
    end

    it 'gives up with Busy when no slot frees up in time' do
      described_class.max_per_host = 1
      described_class.wait_seconds = 0.2
      holder = Thread.new { described_class.with_slot(url) { sleep 1 } }
      sleep 0.05 until described_class.in_flight(url) == 1
      started = Time.now
      expect { described_class.with_slot('https://tests.example.org/b') { :never } }
        .to raise_error(described_class::Busy, /all 1 slots for tests\.example\.org stayed busy/)
      expect(Time.now - started).to be < 1
    ensure
      holder&.join
    end
  end

  it 'frees the slot when the call raises' do
    described_class.mode = 'enforce'
    described_class.max_per_host = 1
    expect { described_class.with_slot(url) { raise 'boom' } }.to raise_error('boom')
    expect(described_class.in_flight(url)).to eq(0)
  end

  describe 'Champion::Core test calls' do
    let(:core) { Champion::Core.new }
    let(:ok) { Struct.new(:status, :body) { def to_s = body }.new(Struct.new(:success?).new(true), '{"@graph": []}') }
    let(:endpoints) { (1..5).map { |i| { testid: "t#{i}", endpoint: "https://tests.example.org/#{i}" } } }

    def two_simultaneous_assessments
      allow(Champion::HTTPClient).to receive(:post) do
        sleep 0.05
        ok
      end
      runs = Array.new(2) do
        Thread.new { core.execute_on_endpoints(subject: 'https://example.org/x', endpoints: endpoints, bmid: 'b') }
      end
      runs.map(&:value)
    end

    it 'in log mode, lets two assessments run as before (3 each at most) and only records the load' do
      described_class.max_per_host = 2
      expect { two_simultaneous_assessments }.to output(/\[test-host-load\]/).to_stderr
      expect(described_class.peak('https://tests.example.org/1')).to eq(6) # 2 runs x PER_HOST_TEST_CONCURRENCY
    end

    it 'in enforce mode, caps the two assessments together, not each on its own' do
      described_class.mode = 'enforce'
      described_class.max_per_host = 2
      two_simultaneous_assessments
      expect(described_class.peak('https://tests.example.org/1')).to eq(2)
    end

    it 'reports a test that could not get a slot (enforce mode) as an error, not a hang' do
      allow(described_class).to receive(:with_slot)
        .and_raise(described_class::Busy.new('tests.example.org', 4, 60))
      result = core.run_test(testapi: 'https://tests.example.org/1', guid: 'https://example.org/x')
      expect(result['error']).to include('stayed busy')
    end
  end
end
