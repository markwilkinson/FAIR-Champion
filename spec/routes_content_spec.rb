# spec/routes_content_spec.rb
require_relative 'spec_helper'

# Ensure routes are registered once
Champion::ChampionApp.set_routes
puts "Registered GET routes: #{Champion::ChampionApp.routes['GET']&.map { |r| r[0].to_s }&.inspect || 'No GET routes'}"

# RSpec tests for Sinatra routes in routes.rb, focusing on content type negotiation.
# Assumes routes.rb is in lib/ and defines routes in Champion::ChampionApp.
RSpec.describe 'Champion Routes' do
  include Rack::Test::Methods

  def app
    Champion::ChampionApp
  end

  # Mock Champion::Core for test-related routes
  before do
    core_instance = instance_double('Champion::Core')
    allow(Champion::Core).to receive(:new).and_return(core_instance)
    test_obj = Champion::Test.new(identifier: 'test1', title: 'Test 1', description: 'A test')
    allow(core_instance).to receive(:get_tests).with(no_args).and_return([test_obj])
    allow(core_instance).to receive(:get_tests).with(hash_including(testid: 'test1')).and_return([test_obj])
  end

  # Mock Algorithm class for algorithm-related routes
  before do
    allow(Algorithm).to receive(:list).and_return(
      { 'algo1' => ['Algorithm 1', 'Scoring Function'] }
    )
    allow(Algorithm).to receive(:retrieve_by_id).with(algorithm_id: 'algo1').and_return('https://docs.google.com/spreadsheets/d/algo1')
    allow(Algorithm).to receive(:generate_assess_algorithm_openapi).with(hash_including(algorithmid: 'algo1')).and_return({ openapi: '3.0.0' })
    allow(Algorithm).to receive(:new).and_return(algorithm_mock)
    allow(Algorithm).to receive(:list).and_return([{identifier: "123", title: "mock", description: "desc"}])
    allow(algorithm_mock).to receive(:register).and_return(registration(:accepted, 'Registered with the FDP Index.'))
    allow(algorithm_mock).to receive(:algorithm_id).and_return('d/algo1')
    allow(algorithm_mock).to receive(:algorithm_guid).and_return('algo1')
    allow(algorithm_mock).to receive(:gather_metadata).and_return(RDF::Graph.new)
    allow(algorithm_mock).to receive(:valid).and_return(true)
    allow(algorithm_mock).to receive(:process).and_return({ resultset: '{}' })
  end
  let(:algorithm_mock) { instance_double('Algorithm') }

  def registration(outcome, message, warnings = [])
    Champion::FDPIndexRegistration::Result.new(outcome: outcome, message: message, warnings: warnings)
  end

  # Registering a test or an algorithm: the person gets the FDP Index's verdict.
  describe 'registration feedback' do
    let(:sheet) { 'https://docs.google.com/spreadsheets/d/algo1' }

    it 'goes straight to the algorithm page when the Index accepts it cleanly' do
      post '/champion/algorithms/new', { calculation_uri: sheet }
      expect(last_response.status).to eq(302)
      expect(last_response.location).to end_with('/champion/algorithms/d/algo1/display')
    end

    it 'shows the reason when the Index rejects the algorithm (422, no link onward)' do
      allow(algorithm_mock).to receive(:register)
        .and_return(registration(:rejected, 'The FDP Index rejected X: registered URI is not described'))
      post '/champion/algorithms/new', { calculation_uri: sheet }
      expect(last_response.status).to eq(422)
      expect(last_response.body).to include('Registration failed', 'registered URI is not described')
      expect(last_response.body).not_to include('Continue to its page')
    end

    it "shows the Index's warnings, escaped, with a link onward" do
      allow(algorithm_mock).to receive(:register)
        .and_return(registration(:accepted_with_warning, 'Registered X, with 1 warning(s).', ['DataService <x> is dead']))
      post '/champion/algorithms/new', { calculation_uri: sheet }
      expect(last_response.status).to eq(200)
      expect(last_response.body).to include('DataService &lt;x&gt; is dead') # escaped, not raw markup
      expect(CGI.unescapeHTML(last_response.body)).to include('href="/champion/algorithms/d/algo1/display"')
    end

    it 'returns the outcome of a test registration as JSON, with a matching status' do
      allow(Champion::Core.new).to receive(:register_test)
        .and_return(registration(:rejected, 'The FDP Index rejected T: harvest was empty'))
      post '/champion/tests/new', { test_turtle: 'https://example.org/t.ttl' }.to_json,
           { 'CONTENT_TYPE' => 'application/json', 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(422)
      expect(JSON.parse(last_response.body)).to include('outcome' => 'rejected', 'message' => 'The FDP Index rejected T: harvest was empty')
    end

    it 'shows a successful test registration on the HTML page' do
      allow(Champion::Core.new).to receive(:register_test)
        .and_return(registration(:accepted, 'Registered https://example.org/t.ttl with the FDP Index.'))
      post '/champion/tests/new', { test_turtle: 'https://example.org/t.ttl' }, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(200)
      expect(CGI.unescapeHTML(last_response.body)).to include('Registered https://example.org/t.ttl with the FDP Index.')
    end

    it 'asks for the record URL when none is given' do
      post '/champion/tests/new', { test_turtle: '' }, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(400)
    end
  end


  describe 'GET /champion/tests/' do

    it 'returns HTML for text/html' do
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{text/html})
    end

    it 'returns JSON for application/json' do
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end

    # it 'returns JSON for application/ld+json' do
    #   get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'application/ld+json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{application/json})
    #   expect { JSON.parse(last_response.body) }.not_to raise_error
    # end

    it 'returns JSON for application/json with quality score' do
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'application/json;q=0.9' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end
  end

  describe 'GET /champion/tests/:testid' do
    it 'returns HTML for text/html' do
      get '/champion/tests/test1', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{text/html})
    end

    it 'returns JSON for application/json' do
      get '/champion/tests/test1', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end

    # It used to return the string "#<Champion::Test:0x…>" (still valid JSON,
    # which is why the spec above never caught it).
    it "returns the test's details as a JSON object" do
      get '/champion/tests/test1', {}, { 'HTTP_ACCEPT' => 'application/json' }
      body = JSON.parse(last_response.body)
      expect(body).to be_a(Hash)
      expect(body).to include('identifier' => 'test1', 'title' => 'Test 1', 'description' => 'A test')
      expect(body.keys).to match_array(%w[identifier title description endpoint openapi dimension objects domain
                                          benchmark_or_metric])
    end

    it 'returns 404 (not "null") for a test that is not registered' do
      allow(Champion::Core.new).to receive(:get_tests).with(hash_including(testid: 'nope')).and_return([])
      get '/champion/tests/nope', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(404)
      expect(JSON.parse(last_response.body)['error']).to include('nope')
    end

    # it 'returns JSON for application/ld+json' do
    #   get '/champion/tests/test1', {}, { 'HTTP_ACCEPT' => 'application/ld+json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{application/json})
    #   expect { JSON.parse(last_response.body) }.not_to raise_error
    # end

    it 'returns JSON for application/json with quality score' do
      get '/champion/tests/test1', {}, { 'HTTP_ACCEPT' => 'application/json;q=0.8' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end
  end

  describe 'GET /champion/algorithms/' do
    # figure out how to mock .list
    # it 'returns HTML for text/html' do
    #   get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'text/html' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/html})
    # end

    it 'returns JSON for application/json' do
      get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end

    # it 'returns JSON for application/ld+json' do
    #   get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'application/ld+json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{application/json})
    #   expect { JSON.parse(last_response.body) }.not_to raise_error
    # end

    it 'returns JSON for application/json with quality score' do
      get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'application/json;q=0.9' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end
  end

  describe 'GET /champion/algorithms/:algorithmid' do
    it 'returns HTML for text/html' do
      get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{text/html})
    end

    # it 'returns Turtle for application/json due to workaround' do
    #   get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'application/json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/turtle})
    # end

    # it 'returns Turtle for application/ld+json due to workaround' do
    #   get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'application/ld+json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/turtle})
    # end

    it 'returns Turtle for text/turtle' do
      get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'text/turtle' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{text/turtle})
    end

    # it 'returns Turtle for application/json with quality score' do
    #   get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'application/json;q=0.8' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/turtle})
    # end
  end

  # Re-scoring an existing result set: every documented input shape must reach
  # Algorithm.new as a JSON string with no guid (JSON {"resultset": …} without
  # a guid used to crash on nil.strip).
  describe 'POST /champion/assess/algorithm/:algorithmid (re-scoring a result set)' do
    let(:rs) { '{"@context": "https://w3id.org/ftr/context", "@graph": []}' }
    let(:json_headers) { { 'HTTP_ACCEPT' => 'application/json', 'CONTENT_TYPE' => 'application/json' } }

    def expect_rescored_with(resultset)
      expect(last_response.status).to eq(200)
      expect(Algorithm).to have_received(:new).with(hash_including(guid: nil, resultset: resultset))
    end

    it 'accepts {"resultset": "<string>"} without a guid' do
      post '/champion/assess/algorithm/algo1', { resultset: rs }.to_json, json_headers
      expect_rescored_with(rs)
    end

    it 'accepts {"resultset": {…}} sent as a JSON object' do
      post '/champion/assess/algorithm/algo1', { resultset: JSON.parse(rs) }.to_json, json_headers
      expect_rescored_with(JSON.parse(rs).to_json)
    end

    it 'accepts the result set itself as the body (as the README documents)' do
      post '/champion/assess/algorithm/algo1', rs, json_headers
      expect_rescored_with(rs)
    end

    it 'accepts a file upload without a guid, even with an empty resultset field' do
      file = Rack::Test::UploadedFile.new(StringIO.new(rs), 'application/ld+json', original_filename: 'rs.jsonld')
      post '/champion/assess/algorithm/algo1', { resultset: '', file: file }, { 'HTTP_ACCEPT' => 'application/json' }
      expect_rescored_with(rs)
    end

    it 'treats a blank guid and no result set as missing input (400)' do
      post '/champion/assess/algorithm/algo1', { guid: '  ' }.to_json, json_headers
      expect(last_response.status).to eq(400)
    end
  end

  describe 'POST /champion/assess/algorithm/:algorithmid' do
    let(:payload) { { guid: 'https://example.org/target/456' }.to_json }

    # it 'returns HTML for text/html' do
    #   post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'text/html', 'CONTENT_TYPE' => 'application/json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/html})
    # end

    it 'returns JSON for application/json' do
      post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'application/json', 'CONTENT_TYPE' => 'application/json' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end

    # it 'returns JSON for application/ld+json' do
    #   post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'application/ld+json', 'CONTENT_TYPE' => 'application/json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{application/json})
    #   expect { JSON.parse(last_response.body) }.not_to raise_error
    # end

    it 'returns JSON for application/json with quality score' do
      post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'application/json;q=0.9', 'CONTENT_TYPE' => 'application/json' }
      expect(last_response.status).to eq(200)
      expect(last_response.content_type).to match(%r{application/json})
      expect { JSON.parse(last_response.body) }.not_to raise_error
    end

    it 'returns 207 Multi-Status (JSON) when the TestResultSet contains an error result' do
      allow(algorithm_mock).to receive(:process).and_return({ resultset: '{}', has_errors: true })
      post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'application/json', 'CONTENT_TYPE' => 'application/json' }
      expect(last_response.status).to eq(207)
    end

    it 'returns 207 Multi-Status (HTML) when the TestResultSet contains an error result' do
      allow(algorithm_mock).to receive(:process).and_return(
        { resultset: '{}', has_errors: true, metadata: RDF::Graph.new, test_results: {}, narratives: [],
          testedguid: 'https://example.org/target/456', guidances: [], tests: [], conditions: [] }
      )
      post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'text/html', 'CONTENT_TYPE' => 'application/json' }
      expect(last_response.status).to eq(207)
    end

    # it 'returns JSON-LD string for text/turtle' do
    #   post '/champion/assess/algorithm/algo1', payload, { 'HTTP_ACCEPT' => 'text/turtle', 'CONTENT_TYPE' => 'application/json' }
    #   expect(last_response.status).to eq(200)
    #   expect(last_response.content_type).to match(%r{text/turtle})
    # end
  end

  # The public base URL used in page examples and algorithm identifiers:
  # CHAMPION_BASE_URL when set, otherwise the address the request arrived on.
  describe 'public base URL (CHAMPION_BASE_URL)' do
    around do |example|
      saved = ENV.fetch('CHAMPION_BASE_URL', nil)
      example.run
    ensure
      saved.nil? ? ENV.delete('CHAMPION_BASE_URL') : ENV['CHAMPION_BASE_URL'] = saved
    end

    it 'uses CHAMPION_BASE_URL in the example command on the tests page' do
      ENV['CHAMPION_BASE_URL'] = 'https://w3id.org/FAIR-Champion/'
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.body)
        .to include('curl -L -H "Accept: application/json" https://w3id.org/FAIR-Champion/tests/')
    end

    it "falls back to the request's own address when CHAMPION_BASE_URL is unset" do
      ENV.delete('CHAMPION_BASE_URL')
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'text/html', 'HTTP_HOST' => 'champion.example.net' }
      expect(last_response.body).to include('http://champion.example.net/champion/tests/')
      expect(last_response.body).not_to include('ostrails')
    end

    it 'mints algorithm identifiers under CHAMPION_BASE_URL' do
      ENV['CHAMPION_BASE_URL'] = 'https://w3id.org/FAIR-Champion'
      get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'text/turtle' }
      expect(Algorithm).to have_received(:new).with(hash_including(baseURI: 'https://w3id.org/FAIR-Champion'))
    end

    it "mints algorithm identifiers under the request's own address when unset" do
      ENV.delete('CHAMPION_BASE_URL')
      get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'text/turtle', 'HTTP_HOST' => 'champion.example.net' }
      expect(Algorithm).to have_received(:new).with(hash_including(baseURI: 'http://champion.example.net/champion'))
    end
  end

  describe 'when the overall cap for a test server stays full' do
    it 'answers a single-test request with 503 + Retry-After, not a 500' do
      allow(Champion::Core.new).to receive(:proxy_test)
        .and_raise(Champion::TestHostLimiter::Busy.new('tests.example.org', 4, 60))
      post '/champion/test-execution-proxy',
           { endpoint: 'https://tests.example.org/assess/test/x', resource_identifier: 'https://example.org/x' },
           { 'HTTP_ACCEPT' => 'application/json' }
      expect(last_response.status).to eq(503)
      expect(last_response.headers['Retry-After']).to eq(Champion::ChampionApp::DOWNSTREAM_RETRY_AFTER_SECONDS.to_s)
      body = JSON.parse(last_response.body)
      expect(body).to include('error' => 'Test server busy', 'test_host' => 'tests.example.org')
    end
  end

  describe 'POST /champion/harvest_only' do
    let(:w3id) { 'https://w3id.org/FAIR_Tests/assess/test/fc_harvest_only' }
    let(:deployed) { 'https://tests.example.org/tests/assess/test/fc_harvest_only' }

    it 'calls the harvest-only test by its persistent identifier, through the 307' do
      allow(Champion::Core).to receive(:new).and_call_original # real HTTP path, stubbed by WebMock
      stub_request(:post, w3id).to_return(status: 307, headers: { 'Location' => deployed })
      stub_request(:post, deployed)
        .with(body: { resource_identifier: 'https://doi.org/10.1038/sdata.2016.18' }.to_json)
        .to_return(status: 200, body: '{"harvested": true}')

      post '/champion/harvest_only', { resource_identifier: 'https://doi.org/10.1038/sdata.2016.18' }.to_json,
           { 'CONTENT_TYPE' => 'application/json' }

      expect(last_response.body).to eq('{"harvested": true}')
      expect(a_request(:post, w3id)).to have_been_made.once
    end
  end

  describe 'POST /champion/test-execution-proxy (metadata file upload)' do
    let(:w3id) { 'https://w3id.org/FAIR_Tests/assess/test/fc_example' }
    let(:target) { 'https://tests.example.org/tests/assess/test/fc_example' }
    let(:crate) { '{"@context": "https://w3id.org/ro/crate/1.1/context", "@graph": []}' }
    let(:upload) do
      Rack::Test::UploadedFile.new(StringIO.new(crate), 'application/json', original_filename: 'ro-crate-metadata.json')
    end

    it 'forwards the upload as a single "file" field, through a 307' do
      stub_request(:post, w3id).to_return(status: 307, headers: { 'Location' => target })
      stub_request(:post, target).to_return(status: 200, body: '{}')

      post '/champion/test-execution-proxy',
           { endpoint: w3id, submission_mode: 'metadata_file', metadata_file: upload }

      expect(a_request(:post, target).with do |req|
        req.headers['Content-Type'].to_s.start_with?('multipart/form-data') &&
          req.body.include?('name="file"; filename="ro-crate-metadata.json"') &&
          req.body.include?(crate) &&
          !req.body.include?('file[tempfile]')
      end).to have_been_made.once
    end
  end

  # Issue #44: an FDP Index failure is the Index's fault, reported as 503.
  describe 'when the FDP Index fails' do
    let(:index_failure) do
      Champion::DownstreamServiceError.new(
        service: Champion::FDPIndex::SERVICE_NAME,
        service_endpoint: 'https://tools.ostrails.eu/repositories/fdpindex-fdp',
        detail: 'Query evaluation error: Insufficient free Heap Memory <b>154Mb</b>'
      )
    end
    let(:payload) { { guid: 'https://example.org/target/456' }.to_json }

    def expect_downstream_json_503
      expect(last_response.status).to eq(503)
      expect(last_response.headers['Retry-After']).to eq(Champion::ChampionApp::DOWNSTREAM_RETRY_AFTER_SECONDS.to_s)
      expect(last_response.content_type).to match(%r{application/json})
      body = JSON.parse(last_response.body)
      expect(body['error']).to eq('Downstream service unavailable')
      expect(body['service']).to eq(Champion::FDPIndex::SERVICE_NAME)
      expect(body['message']).to include('not a fault in Champion')
      expect(body['detail']).to include('Insufficient free Heap Memory')
    end

    it 'GET /champion/algorithms/ (JSON) returns 503 naming the Index' do
      allow(Algorithm).to receive(:list).and_raise(index_failure)
      get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect_downstream_json_503
    end

    it 'GET /champion/algorithms/ (HTML) returns a 503 error page with the Index detail escaped' do
      allow(Algorithm).to receive(:list).and_raise(index_failure)
      get '/champion/algorithms/', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(503)
      expect(last_response.content_type).to match(%r{text/html})
      expect(last_response.body).to include(Champion::FDPIndex::SERVICE_NAME)
      expect(last_response.body).to include('&lt;b&gt;154Mb')
      expect(last_response.body).not_to include('<b>154Mb')
    end

    it 'GET /champion/assess/algorithms/new returns 503' do
      allow(Algorithm).to receive(:list).and_raise(index_failure)
      get '/champion/assess/algorithms/new', {}, { 'HTTP_ACCEPT' => 'text/html' }
      expect(last_response.status).to eq(503)
    end

    it 'GET /champion/tests/ (JSON) returns 503 naming the Index' do
      allow(Champion::Core.new).to receive(:get_tests).and_raise(index_failure)
      get '/champion/tests/', {}, { 'HTTP_ACCEPT' => 'application/json' }
      expect_downstream_json_503
    end

    it 'POST /champion/assess/algorithm/:algorithmid (JSON) returns 503 naming the Index' do
      allow(algorithm_mock).to receive(:process).and_raise(index_failure)
      post '/champion/assess/algorithm/algo1', payload,
           { 'HTTP_ACCEPT' => 'application/json', 'CONTENT_TYPE' => 'application/json' }
      expect_downstream_json_503
    end

    it 'GET /champion/algorithms/:algorithmid returns 503' do
      allow(algorithm_mock).to receive(:gather_metadata).and_raise(index_failure)
      get '/champion/algorithms/algo1', {}, { 'HTTP_ACCEPT' => 'text/turtle' }
      expect(last_response.status).to eq(503)
    end
  end
end