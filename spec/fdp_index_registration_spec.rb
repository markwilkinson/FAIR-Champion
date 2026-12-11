# spec/fdp_index_registration_spec.rb
require 'spec_helper'

# The person registering a test or algorithm must get a real answer, from either
# kind of registration endpoint, never "go and check the Index yourself".
RSpec.describe Champion::FDPIndexRegistration do
  let(:record) { 'https://w3id.org/FAIR-Champion/algorithms/d/abc' }
  let(:entries_url) { %r{\Ahttps://index\.example\.org/entries\?} }
  let(:failures_url) { %r{\Ahttps://index\.example\.org/failures\?} }

  around do |example|
    saved = ENV.fetch('FDP_INDEX_PROXY', nil)
    ENV['FDP_INDEX_PROXY'] = 'https://index.example.org/'
    described_class.poll_interval = 0
    described_class.poll_timeout = 0.3
    example.run
  ensure
    ENV['FDP_INDEX_PROXY'] = saved
    described_class.poll_interval = nil
    described_class.poll_timeout = nil
  end

  def json(body, status: 200)
    { status: status, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  def entries(*list)
    json({ entries: list, total: list.size, limit: 500, offset: 0 })
  end

  def entry(last_checked:, status: 'accepted', warnings: [], url: record)
    { uri: url, url: url, status: status, last_checked: last_checked, warnings: warnings }
  end

  def failure(date, reason, url: record)
    { url: url, date: date, reason: reason }
  end

  def accept_ping
    stub_request(:post, 'https://index.example.org/')
      .with(body: { clientUrl: record }.to_json).to_return(status: 204)
  end

  context 'with an asynchronous Index (POST answers 204; outcome read back)' do
    it 'reports a new entry as accepted' do
      accept_ping
      stub_request(:get, entries_url).to_return(entries, entries(entry(last_checked: '2026-12-11T15:00:01')))
      stub_request(:get, failures_url).to_return(json([]))

      result = described_class.register(record)
      expect(result.outcome).to eq(:accepted)
      expect(result).to be_success
    end

    it 'passes on the warnings of an entry accepted with warnings' do
      accept_ping
      stub_request(:get, entries_url).to_return(
        entries, entries(entry(last_checked: 't1', status: 'accepted_with_warning', warnings: ['DataService X is dead: HTTP 404']))
      )
      stub_request(:get, failures_url).to_return(json([]))

      result = described_class.register(record)
      expect(result.outcome).to eq(:accepted_with_warning)
      expect(result.warnings).to eq(['DataService X is dead: HTTP 404'])
    end

    it 'reports a rejection with the reason the Index gives' do
      accept_ping
      stub_request(:get, entries_url).to_return(entries)
      stub_request(:get, failures_url).to_return(
        json([failure('2026-12-01T10:00:00', 'older failure')]),
        json([failure('2026-12-11T15:00:02', 'registered URI is not described'), failure('2026-12-01T10:00:00', 'older failure')])
      )

      result = described_class.register(record)
      expect(result.outcome).to eq(:rejected)
      expect(result.message).to include('registered URI is not described')
      expect(result.message).not_to include('older failure')
    end

    it 'does not mistake an unchanged existing entry for success when re-registration fails' do
      accept_ping
      stub_request(:get, entries_url).to_return(entries(entry(last_checked: 'old')))
      stub_request(:get, failures_url).to_return(json([]), json([failure('new', 'harvest was empty')]))

      result = described_class.register(record)
      expect(result.outcome).to eq(:rejected)
      expect(result.message).to include('harvest was empty')
    end

    it 'says honestly when the Index has not finished checking in time' do
      accept_ping
      stub_request(:get, entries_url).to_return(entries(entry(last_checked: 'old')))
      stub_request(:get, failures_url).to_return(json([]))

      result = described_class.register(record)
      expect(result.outcome).to eq(:unconfirmed)
      expect(result).not_to be_success
    end

    it 'finds the entry beyond the first page of the listing' do
      stub_const("#{described_class}::ENTRIES_PAGE_SIZE", 1)
      accept_ping
      other = entry(last_checked: 'x', url: 'https://other.example.org/r')
      stub_request(:get, %r{/entries\?limit=1&offset=0}).to_return(json({ entries: [other], total: 2 }))
      stub_request(:get, %r{/entries\?limit=1&offset=1}).to_return(
        json({ entries: [], total: 1 }), json({ entries: [entry(last_checked: 't1')], total: 2 })
      )
      stub_request(:get, failures_url).to_return(json([]))

      expect(described_class.register(record).outcome).to eq(:accepted)
    end

    it "reports the Index's own refusal of a malformed URL" do
      stub_request(:get, entries_url).to_return(entries)
      stub_request(:get, failures_url).to_return(json([]))
      stub_request(:post, 'https://index.example.org/')
        .to_return(json({ error: "'clientUrl' must be a http(s) URL" }, status: 400))

      result = described_class.register(record)
      expect(result.outcome).to eq(:rejected)
      expect(result.message).to include("'clientUrl' must be a http(s) URL")
    end
  end

  context 'with a synchronous proxy (outcome in the POST response)' do
    before do
      stub_request(:get, entries_url).to_return(status: 404)
      stub_request(:get, failures_url).to_return(status: 404)
    end

    it 'reports success from the response' do
      stub_request(:post, 'https://index.example.org/')
        .to_return(json({ status: 'success', message: "Registered #{record}" }))
      result = described_class.register(record)
      expect(result.outcome).to eq(:accepted)
      expect(result.message).to include("Registered #{record}")
    end

    it "reports a failure with the proxy's own error text" do
      stub_request(:post, 'https://index.example.org/').to_return(status: 500, body: 'could not parse the Turtle')
      result = described_class.register(record)
      expect(result.outcome).to eq(:rejected)
      expect(result.message).to include('could not parse the Turtle')
    end
  end

  it 'treats an unreachable Index as a downstream failure (503), not a Champion error' do
    stub_request(:get, entries_url).to_return(entries)
    stub_request(:get, failures_url).to_return(json([]))
    stub_request(:post, 'https://index.example.org/').to_raise(Errno::ECONNREFUSED)
    expect { described_class.register(record) }.to raise_error(Champion::DownstreamServiceError)
  end
end
