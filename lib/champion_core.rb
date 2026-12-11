require 'json'
require 'securerandom'
require 'sparql'
require 'sparql/client'
require 'linkeddata'
require 'safe_yaml'
require 'rdf/nquads'
require 'uri'
require 'ftr_ruby'
require_relative 'fdp_index'
require_relative 'champion_http_client'
require_relative 'fdp_index_registration'
require_relative 'test_host_limiter'

# The Champion module provides core functionality for executing assessments and tests
# against digital objects using RDF, SPARQL, and external APIs.
module Champion
  # The Core class handles assessment execution, test endpoint retrieval, and test execution
  # for the Champion application, interacting with SPARQL endpoints and external test APIs.
  class Core
    # @!attribute testhost
    #   @return [String, nil] The hostname for test services.
    # @!attribute champhost
    #   @return [String, nil] The hostname for the Champion application.
    attr_accessor :testhost, :champhost

    # Initializes a new Core instance.
    #
    # @return [Core] A new instance of the Core class.
    # @example
    #   core = Champion::Core.new
    def initialize; end

    # NOTE: THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # Executes a benchmark assessment on a digital object by retrieving associated metrics
    # and their test endpoints, then running tests.
    # Note: Future improvements may include using DCAT profiles in Accept headers.
    #
    # @param subject [String] The GUID of the digital object to assess.
    # @param bmid [String] The identifier of the benchmark (e.g., a URI resolving to DCAT).
    # @return [String] A JSON-LD string representing the benchmark assessment results.
    # @todo Implement DCAT profile support in Accept headers for RDF loading.
    # @example
    #   core = Champion::Core.new
    #   result = core.run_benchmark_assessment(subject: 'https://example.org/target/456', bmid: 'https://example.org/benchmark/123')
    #   puts result
    def run_benchmark_assessment(subject:, bmid:)
      # BMID is the id of the benchmark.  I resolve it to DCAT turtle (or whatever)
      # TODO THIS WILL EVENTUALLY USE the dcat profile in the Accept headers!
      #       repo = RDF::Repository.new
      #       repo.load("https://ruby-rdf.github.io/rdf/etc/doap.ttl",
      #           headers: { "Accept" => "text/turtle;q=1.0, application/rdf+xml;q=0.8" })
      #       puts "Loaded #{repo.count} statements"
      bm_dcat = RDF::Repository.load(bmid)
      query = <<-SPARQL
      SELECT ?metric
        WHERE { ?s <https://w3id.org/ftr#hasAssociatedMetric> ?metric }
      SPARQL
      solutions = SPARQL.execute(query, bm_dcat)
      metrics = # get the URIs of the metrics, to look-up in FDP
        solutions.map do |metricsol|
          metricsol[:metric].value
        end
      warn "FOUND METRICS #{metrics}"
      endpoints = []
      metrics.each do |metric|
        pairs = get_test_endpoints_for_metric(metric: metric)
        warn "FOUND ENDPOINT LIST PAIRS #{pairs.inspect}"
        pairs.each do |testid, endpoint|
          endpoints << [testid, endpoint]
        end
      end
      endpointurls = endpoints.map { |_testid, endpoint| endpoint }

      # now execute
      execute_on_endpoints(subject: subject, endpoints: endpointurls, bmid: bmid)
    end

    # NOTE: THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # Retrieves test endpoints associated with a given metric from the FDP index.
    #
    # @param metric [String] The URI of the metric (e.g., a DOI from FAIRsharing).
    # @return [Array<Array<String>>] A list of [testid, endpoint] pairs.
    # @example
    #   core = Champion::Core.new
    #   endpoints = core.get_test_endpoints_for_metric(metric: 'https://fairsharing.org/metric/123')
    #   puts endpoints
    def get_test_endpoints_for_metric(metric:)
      # metrics contains the Metric DOI from fairsharing.  Now lookip against FDP Index to get the tests
      # <http://semanticscience.org/resource/SIO_000233>
      endpoints = []

      # Define your SPARQL query to get the associated test for a metric
      # TODO CAN I GET THE API HERE?  YES?
      query = <<-SPARQL
        PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
        PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
        SELECT distinct ?testid ?endpoint WHERE {
          ?testid <http://semanticscience.org/resource/SIO_000233> <#{metric.strip}> . # is implementation of
          ?testid <http://www.w3.org/ns/dcat#endpointURL> ?endpoint .
        }
      SPARQL

      # Execute the query
      solutions = Champion::FDPIndex.query(query)
      solutions.each do |result|
        endpoints << [result[:testid].value, result[:endpoint].value]
      end
      endpoints
    end

    # NOTE: THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # NOTE THAT BENCHMARK ASSESSMENTS ARE NEVER USED ANYMORE!!
    # Retrieves the endpoint URL for a specific test ID from the FDP index.
    # Note: Consider retrieving directly from DCAT instead of the registry in the future.
    #
    # @param testid [String] The identifier of the test (full URI or local ID).
    # @return [String] The endpoint URL for the test.
    # @todo Explore retrieving endpoint directly from DCAT instead of the FDP registry.
    # @example
    #   core = Champion::Core.new
    #   endpoint = core.get_test_endpoint_for_testid(testid: 'https://tests.ostrails.eu/tests/test1')
    #   puts endpoint
    def get_test_endpoint_for_testid(testid:)
      # Define your SPARQL query to get the associated endpoint for a testid
      query = <<-SPARQL
        PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
        PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
        SELECT distinct ?endpoint WHERE {
          <#{testid.to_s.strip}> <http://www.w3.org/ns/dcat#endpointURL> ?endpoint .
        }
      SPARQL

      # Execute the query
      warn "\n\n\n\nQuery against #{Configuration.fdp_index_sparql}  is \n#{query}\n\n\n\n"
      solutions = Champion::FDPIndex.query(query)
      warn solutions.inspect

      unless solutions.first
        warn "No endpointURL found in the FDP index for test #{testid} — skipping"
        return nil
      end

      solutions.first[:endpoint].value # can be onlhy one
    end

    # Maximum number of tests run concurrently against any single host.
    # Champion treats tests as fully independent and normally fires them all
    # in parallel — efficient, since most tests live on different servers.
    # But several of the most-used tests happen to share the same backend
    # (e.g. most OSTrails core tests live on tests.ostrails.eu), and
    # unbounded parallelism against one host can saturate it. Grouping by
    # host preserves full cross-host parallelism while capping concurrency
    # within any single host. Configurable via CHAMPION_PER_HOST_TEST_CONCURRENCY.
    PER_HOST_TEST_CONCURRENCY = Integer(ENV.fetch('CHAMPION_PER_HOST_TEST_CONCURRENCY', 3))

    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    # Executes tests on multiple endpoints and generates a JSON-LD result set.
    # Tests are grouped by destination host; different hosts run fully in
    # parallel, but tests sharing the same host are capped at
    # {PER_HOST_TEST_CONCURRENCY} concurrent requests to avoid saturating it.
    #
    # @param subject [String] The GUID of the digital object to assess.
    # @param endpoints [Array<String>] The list of test endpoint URLs.
    # @param bmid [String] The identifier of the benchmark.
    # @return [String] A JSON-LD string representing the test results.
    # @example
    #   core = Champion::Core.new
    #   endpoints = ['https://tests.ostrails.eu/assess/test/test1']
    #   result = core.execute_on_endpoints(subject: 'https://example.org/target/456', endpoints: endpoints, bmid: 'https://example.org/benchmark/123')
    #   puts result
    def execute_on_endpoints(subject:, endpoints:, bmid:)
      # endpoints = [{testid: test[:testid], endpoint: test[:endpoint] }...]
      mutex = Mutex.new
      results = []

      # Split the algorithm's tests into one list per destination host —
      # e.g. all the tests.ostrails.eu tests end up in one group, all the
      # w3id.org ones in another, etc.
      # This is done to try to be polite to the test hosts: we want to run tests in 
      # parallel, but not so many that we saturate any one host. So we run all the hosts in parallel, 
      # but within each host we run only a limited number of tests at once (PER_HOST_TEST_CONCURRENCY). 
      grouped = endpoints.group_by { |idpair| endpoint_host(idpair[:endpoint]) }

      # Two levels of threading here, on purpose:
      #
      #   OUTER (host_threads) — one thread per distinct host, all started
      #   together. This is what gives us full cross-host parallelism: a
      #   host with 1 test and a host with 20 tests both start working at
      #   the same instant, and neither waits on the other.
      #
      #   INNER (batch_threads) — *within* one host's own thread, its tests
      #   are run in batches of at most PER_HOST_TEST_CONCURRENCY at a time
      #   (via each_slice), joining each batch before starting the next.
      #   This is what caps concurrency against any single host: a host
      #   with 20 tests runs them 3-at-a-time in ~7 sequential rounds,
      #   however many *other* hosts are also being hit at the same time.
      host_threads = grouped.map do |_host, host_endpoints|
        Thread.new do
          host_endpoints.each_slice(PER_HOST_TEST_CONCURRENCY) do |batch|
            batch_threads = batch.map { |idpair| test_thread(subject:, idpair:, mutex:, results:) }
            batch_threads.each(&:join) # wait for this batch before starting the host's next one
          end
        end
      end
      host_threads.each(&:join) # wait for every host to finish all its batches

      output = Champion::Output.new(benchmarkid: bmid, subject: subject)
      output.build_output(results: results) # returns jsonld
    end

    # @param endpoint [String] a test's endpoint URL
    # @return [String, nil] its host, or nil if the URL can't be parsed
    def endpoint_host(endpoint)
      URI(endpoint).host
    rescue URI::InvalidURIError, ArgumentError
      nil
    end
    private :endpoint_host

    # Spawns a thread running a single test and appending its result (or a
    # synthesized indeterminate result on failure) to the shared, mutex-guarded
    # +results+ array. Extracted from {#execute_on_endpoints} so it can be
    # reused per-host-batch there.
    #
    # @return [Thread]
    def test_thread(subject:, idpair:, mutex:, results:)
      Thread.new do
        begin
          result = run_test(guid: subject, testapi: idpair[:endpoint])
        rescue StandardError => e
          warn "Thread for #{idpair[:testid]} failed unexpectedly: #{e.message}"
          result = error_result(subject: subject, idpair: idpair, message: "Test execution thread failed: #{e.message}")
        end
        if result.is_a?(Hash) && !result.key?('@type') && !result.key?('@graph')
          warn "Test #{idpair[:testid]} returned unexpected result: #{result.inspect}"
          result = error_result(subject: subject, idpair: idpair, message: "Test returned unexpected result: #{result.inspect}")
        end
        mutex.synchronize { results << result }
      end
    end
    private :test_thread

    # Builds a synthesized error result using the canonical FtrRuby::Output
    # builder, so failures are represented identically to real test output
    # (same predicates, same shape) rather than hand-rolled hashes.
    # FtrRuby::Output assigns the TestResult's @id itself.
    #
    # FtrRuby::Output rebuilds ftr:outputFromTest from meta[:protocol] +
    # meta[:host] + meta[:basePath] + meta[:testid] rather than taking a
    # ready-made URI, so idpair[:testid] (the exact string parse_single_test_response
    # in Algorithm matches ftr:outputFromTest against) is passed as protocol/host/basePath
    # together with an empty local testid — the munging in FtrRuby::Output's
    # initializer then reassembles it byte-for-byte instead of appending a
    # second copy of it.
    #
    # @return [Hash] a parsed JSON-LD ftr:TestResult document
    def error_result(subject:, idpair:, message:)
      testid = idpair[:testid].to_s
      testid = 'urn:fairchampion:unknown-test' if testid.strip.empty?

      output = FtrRuby::Output.new(
        testedGUID: subject,
        meta: {
          testname: testid,
          description: 'Test execution error',
          metric: testid,
          testversion: 'n/a',
          protocol: testid,
          host: testid,
          basePath: testid
        }
      )
      output.score = 'error'
      output.comments << message
      JSON.parse(output.createEvaluationResponse)
    end
    private :error_result

    #  THIS IS CALLED BY ALGORITHM via CORE!
    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    #  THIS IS CALLED BY ALGORITHM!
    # Runs a single test against a test API endpoint.
    #
    # @param testapi [String] The API endpoint for the test.
    # @param guid [String] The GUID of the digital object to assess.
    # @return [Hash] The parsed JSON response from the test API.
    #   On failure (non-2xx or transport error), a Hash with an 'error' key.
    # @example
    #   core = Champion::Core.new
    #   result = core.run_test(testapi: 'https://tests.ostrails.eu/tests/test1/api', guid: 'https://example.org/target/456')
    #   puts result
    def run_test(testapi:, guid:)
      begin
        # Overall cap per test host (TestHostLimiter); Busy is reported below
        # like any other failure, so this test becomes an `error` result.
        result = Champion::TestHostLimiter.with_slot(testapi) do
          Champion::HTTPClient.post(
            testapi,
            json: { 'resource_identifier' => guid },
            headers: { 'Accept' => 'application/json' }
          )
        end
        unless result.status.success?
          warn "Test Execution failed with status: #{result.code}"
          warn "Error details: #{result}"
          return JSON.parse({ error: "#{testapi} did not respond happily.  Are you sure the test is registered? #{result.status}" }.to_json)
        end
      rescue StandardError => e
        warn "Test Execution Unexpected error: #{e.message}"
        warn "#{testapi} did not respond happily"
        return JSON.parse({ error: "#{testapi} did not respond happily. Are you sure the test is registered? #{e.message}" }.to_json)
      end
      body = result.to_s.encode('UTF-8', invalid: :replace, undef: :replace, replace: "\u{FFFD}")
      JSON.parse(body)
    end

    # ##############################################################
    #     TESTS
    # ##############################################################

    # Retrieves test metadata from the FDP SPARQL endpoint, optionally filtered by test ID.
    #
    # @param testid [String] The identifier of the test to retrieve (optional; full URI or local ID).
    # @return [Array<Champion::Test>] A list of Test object containing test metadata (identifier, title, description, etc.).
    # @example
    #   core = Champion::Core.new
    #   tests = core.get_tests(testid: 'test1')
    #   tests.each { |test| puts test[:title] }
    def get_tests(testid: nil)
      warn 'IN GET TESTS'
      results = Champion::FDPIndex.query(tests_query)
      if testid
        # A short name (e.g. from /champion/tests/fc_x) or a full URI: match the last
        # path segment EXACTLY. A substring match also returned e.g. fc_x_weak.
        name = short_test_name(testid)
        # (to_a: RDF::Query::Solutions#select means "project variables", not "filter")
        results = results.to_a.select { |res| short_test_name(res[:identifier]) == name }
      end
      build_tests(results)
    end

    # Exact lookup of specific tests by identifier, in ONE query. Used when an
    # algorithm is loaded: a query per test (each over the whole catalogue) made
    # large algorithms slow enough to time out, and matched names fuzzily.
    #
    # @param identifiers [Array<String>] exact identifiers to look up (callers pass
    #   every equivalent form they want matched)
    # @return [Array<Champion::Test>] the tests found (possibly fewer than asked for)
    def get_tests_by_identifiers(identifiers)
      wanted = identifiers.map { |id| id.to_s.strip }.reject(&:empty?).uniq
      return [] if wanted.empty?

      filter = "FILTER(STR(?identifier) IN (#{wanted.map { |id| sparql_string(id) }.join(', ')}))"
      build_tests(Champion::FDPIndex.query(tests_query(filter)))
    end

    private

    def short_test_name(identifier)
      identifier.to_s.strip.sub(%r{/+\z}, '').sub(%r{.*/}, '')
    end

    # A SPARQL string literal for an arbitrary value (identifiers come from
    # algorithm spreadsheets).
    def sparql_string(value)
      escaped = value.gsub('\\', '\\\\\\\\').gsub('"', '\\"').gsub("\n", '\\n').gsub("\r", '\\r')
      "\"#{escaped}\""
    end

    def tests_query(filter = '')
      <<EOQ
      PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      PREFIX dct: <http://purl.org/dc/terms/>
      PREFIX dcat: <http://www.w3.org/ns/dcat#>
      PREFIX sio: <http://semanticscience.org/resource/>
      PREFIX dpv: <https://w3id.org/dpv#>
      PREFIX ftr: <https://w3id.org/ftr#>
      SELECT distinct ?identifier ?title ?description ?endpoint ?openapi ?dimension ?objects ?domain ?benchmark_or_metric WHERE {
        ?sub a <https://w3id.org/ftr#Test> ;
            dct:title ?title ;
            dct:description ?description ;
            dct:identifier ?identifier .
            OPTIONAL {?sub dcat:endpointDescription ?openapi }
            OPTIONAL {?sub dcat:endpointURL ?endpoint }
            # OPTIONAL {?sub dpv:inDimension ?dimension }
            OPTIONAL {?sub dpv:isApplicableFor ?objects }
            OPTIONAL {?sub ftr:applicationArea ?domain  }
            OPTIONAL {?sub sio:SIO_000233 ?benchmark_or_metric  }  # implementation of
            #{filter}
      }
EOQ
    end

    def build_tests(results)
      tests_by_id = Hash.new do |h, k|
        h[k] = {
          title: nil,
          description: nil,
          endpoint: nil,
          openapi: nil,
          # dimension: nil,
          objects: [],
          domain: [],
          benchmark_or_metric: nil
        }
      end

      results.each do |solution|
        id = solution[:identifier].to_s
        entry = tests_by_id[id]

        # Single-valued – keep first non-nil value
        entry[:title]       ||= solution[:title]&.to_s
        entry[:description] ||= solution[:description]&.to_s
        entry[:endpoint]    ||= solution[:endpoint]&.to_s
        entry[:openapi]     ||= solution[:openapi]&.to_s
        entry[:dimension]   ||= solution[:dimension]&.to_s
        entry[:benchmark_or_metric] ||= solution[:benchmark_or_metric]&.to_s
        # Multi-valued – collect unique values
        entry[:objects] << solution[:objects]&.to_s   if solution[:objects]
        entry[:domain]  << solution[:domain]&.to_s    if solution[:domain]
      end

      # build Champion::Test objects
      tests_by_id.map do |id, data|
        Champion::Test.new(
          identifier: id,
          title: data[:title],
          description: data[:description],
          endpoint: data[:endpoint],
          openapi: data[:openapi],
          dimension: data[:dimension],
          objects: data[:objects].to_a, # or .sort, .join(", "), etc.
          domain: data[:domain].to_a, # same
          benchmark_or_metric: data[:benchmark_or_metric]
        )
      end
    end

    public

    def proxy_test(endpoint:, resource_identifier:)
      payload = {
        resource_identifier: resource_identifier.strip # or just 'xxxxx'
        # Add more fields if the API ever requires them in future
      }
      headers = {
        'Accept' => 'application/json' # tells server you'd like JSON back
        # 'Authorization' => 'Bearer your-token'   # uncomment/add if needed
      }

      begin
        response = Champion::TestHostLimiter.with_slot(endpoint) do # overall cap per test host
          Champion::HTTPClient.post(endpoint, json: payload, headers: headers)
        end
        body = response.to_s # usually JSON-LD or assessment result
        if response.status.success?
          warn "Success! Status: #{response.code}"
          warn 'Response body:'
        else
          warn "Test Execution failed with status: #{response.code}"
          warn 'Error details:'
        end
        warn body
      rescue Champion::TestHostLimiter::Busy
        raise # the routes answer 503 + Retry-After for this
      rescue StandardError => e
        # Transport failure: no body to pass on; the caller's parser reports it.
        warn "Test Execution Unexpected error: #{e.message}"
        body = ''
      end
      body # pass JSON back to caller for further processing
    end

    # Registers a test's DCAT record with the FDP Index and reports the outcome.
    # @param test_turtle [String] URL of the test's DCAT record
    # @return [Champion::FDPIndexRegistration::Result]
    # @raise [Champion::DownstreamServiceError] if the FDP Index cannot be reached
    def register_test(test_turtle:)
      warn "client url is #{test_turtle}"
      result = Champion::FDPIndexRegistration.register(test_turtle)
      warn "Test registration #{result.outcome}: #{result.message}"
      result
    end
  end
end
