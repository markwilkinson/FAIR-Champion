# spec/champion_core_spec.rb
require 'spec_helper'

RSpec.describe Champion::Core do
  let(:core) { described_class.new }
  let(:subject) { 'https://example.org/target/456' }
  let(:setid) { 'test_set' }
  let(:bmid) { 'https://example.org/benchmark/123' }

  describe '#get_test_endpoint_for_testid' do
    it 'fetches endpoint for a test ID', :vcr do
      stub_request(:post, 'https://tools.ostrails.eu/repositories/fdpindex-fdp')
        .to_return(
          status: 200,
          body: File.read('spec/support/fixtures/sample_sparql_response.json'),
          headers: { 'Content-Type' => 'application/sparql-results+json' }
        )
      endpoint = core.get_test_endpoint_for_testid(testid: 'https://tests.ostrails.eu/tests/fc_metadata_includes_license')
      expect(endpoint).to eq('https://tests.ostrails.eu/assess/test/fc_metadata_includes_license')
    end
  end

  describe '#run_test' do
    it 'executes a test and returns JSON result', :vcr do
      stub_request(:post, 'https://tests.ostrails.eu/assess/test/fc_metadata_includes_license')
        .with(body: { 'resource_identifier' => subject }.to_json)
        .to_return(status: 200, body: { result: 'pass' }.to_json, headers: { 'Content-Type' => 'application/json' })
      result = core.run_test(
        testapi: 'https://tests.ostrails.eu/assess/test/fc_metadata_includes_license',
        guid: subject
      )
      expect(result).to eq('result' => 'pass')
    end
  end

  describe '#execute_on_endpoints' do
    it 'caps concurrency per host while still running different hosts in parallel' do
      endpoints = (1..5).map { |i| { testid: "a#{i}", endpoint: "https://host-a.example/#{i}" } } +
                  [{ testid: 'b1', endpoint: 'https://host-b.example/1' }]

      in_flight = Hash.new(0)
      max_in_flight = Hash.new(0)
      mutex = Mutex.new

      allow(core).to receive(:run_test) do |**kwargs|
        host = URI(kwargs[:testapi]).host
        mutex.synchronize do
          in_flight[host] += 1
          max_in_flight[host] = [max_in_flight[host], in_flight[host]].max
        end
        sleep 0.05
        mutex.synchronize { in_flight[host] -= 1 }
        { 'status' => 'pass' }
      end

      stub_const('Champion::Core::PER_HOST_TEST_CONCURRENCY', 3)

      result = core.execute_on_endpoints(subject: subject, endpoints: endpoints, bmid: bmid)

      expect(max_in_flight['host-a.example']).to eq(3) # 5 tests, capped at 3
      expect(max_in_flight['host-b.example']).to eq(1) # only 1 test on this host
      expect(result).to be_a(String)
    end

    it 'accepts a real, graph-wrapped test result instead of flagging it as unexpected' do
      # Real test services (and our own error_result helper) both build their
      # response via FtrRuby::Output#createEvaluationResponse, which always
      # produces a multi-subject RDF graph -- so JSON-LD serialization wraps
      # it in a top-level "@graph" array rather than a flat "@type" object.
      # Regression guard for a bug where every real/valid result was wrongly
      # treated as "unexpected" and silently replaced with a synthesized
      # error, because the check only recognized a flat "@type" shape.
      real_test_output = FtrRuby::Output.new(
        testedGUID: subject,
        meta: {
          testname: 'a1', description: 'A test', metric: 'a1',
          testversion: '1.0', protocol: 'https', host: 'host-a.example', basePath: '/a1'
        }
      )
      real_test_output.score = 'pass'
      graph_wrapped_result = JSON.parse(real_test_output.createEvaluationResponse)
      expect(graph_wrapped_result).to include('@graph') # sanity: this is the shape being regression-tested

      allow(core).to receive(:run_test).and_return(graph_wrapped_result)

      result = core.execute_on_endpoints(
        subject: subject,
        endpoints: [{ testid: 'a1', endpoint: 'https://host-a.example/1' }],
        bmid: bmid
      )

      raw_values = JSON.parse(result)['@graph'].filter_map { |node| node['prov:value'] }
      values = raw_values.map { |v| v.is_a?(Hash) ? v['@value'] : v }
      expect(values).to include('pass')
      expect(values).not_to include('error')
    end

    it 'still synthesizes an error result for a genuinely malformed response' do
      allow(core).to receive(:run_test).and_return({ 'error' => 'did not respond happily' })

      result = core.execute_on_endpoints(
        subject: subject,
        endpoints: [{ testid: 'a1', endpoint: 'https://host-a.example/1' }],
        bmid: bmid
      )

      raw_values = JSON.parse(result)['@graph'].filter_map { |node| node['prov:value'] }
      values = raw_values.map { |v| v.is_a?(Hash) ? v['@value'] : v }
      expect(values).to include('error')
    end
  end

  # Test lookup: exact identifiers, one query (a fuzzy, per-test, whole-catalogue
  # lookup returned e.g. fc_x_weak for fc_x and made large algorithms time out).
  describe 'test lookup' do
    let(:index_url) { 'https://tools.ostrails.eu/repositories/fdpindex-fdp' }
    let(:base) { 'https://tests.ostrails.eu/tests/' }

    def sparql_json(*ids)
      { head: { vars: %w[identifier title description endpoint] },
        results: { bindings: ids.map do |id|
          { identifier: { type: 'literal', value: id }, title: { type: 'literal', value: "T #{id}" },
            description: { type: 'literal', value: 'd' },
            endpoint: { type: 'uri', value: id.sub('/tests/', '/tests/assess/test/') } }
        end } }.to_json
    end

    def stub_index(*ids)
      stub_request(:post, index_url)
        .to_return(status: 200, body: sparql_json(*ids), headers: { 'Content-Type' => 'application/sparql-results+json' })
    end

    def sent_query(request)
      URI.decode_www_form(request.body).to_h['query'].to_s
    end

    describe '#get_tests_by_identifiers' do
      it 'asks for exactly the given identifiers, in a single query' do
        stub_index("#{base}fc_metadata_includes_license")
        tests = core.get_tests_by_identifiers(["#{base}fc_metadata_includes_license", 'https://w3id.org/FAIR_Tests/fc_metadata_includes_license'])

        expect(tests.map(&:identifier)).to eq(["#{base}fc_metadata_includes_license"])
        expect(a_request(:post, index_url).with do |req|
          sent_query(req).include?(%(IN ("#{base}fc_metadata_includes_license", "https://w3id.org/FAIR_Tests/fc_metadata_includes_license")))
        end).to have_been_made.once
      end

      it 'makes no query when there is nothing to look up' do
        expect(core.get_tests_by_identifiers([' ', nil])).to eq([])
        expect(a_request(:post, index_url)).not_to have_been_made
      end

      it 'escapes identifiers so a stray quote cannot break (or change) the query' do
        stub_index
        core.get_tests_by_identifiers(['https://example.org/a"b\\c'])
        expect(a_request(:post, index_url).with { |req| sent_query(req).include?('"https://example.org/a\\"b\\\\c"') })
          .to have_been_made.once
      end
    end

    describe '#get_tests with a test name' do
      it 'matches the name exactly, not as a substring (fc_x must not return fc_x_weak)' do
        stub_index("#{base}fc_metadata_includes_license_weak", "#{base}fc_metadata_includes_license")
        ids = core.get_tests(testid: "#{base}fc_metadata_includes_license").map(&:identifier)
        expect(ids).to eq(["#{base}fc_metadata_includes_license"])
        expect(core.get_tests(testid: 'fc_metadata_includes_license').map(&:identifier)).to eq(ids)
      end
    end
  end
end