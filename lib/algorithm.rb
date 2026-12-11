require 'rdf'
require 'rdf/ntriples'
require 'rdf/vocab'
require 'json'
require 'json/ld' # For JSON-LD parsing support
require 'csv'
require 'sparql/client' # doesn't exist apparently
require 'linkeddata'
require 'uri'
require 'dentaku'

require_relative 'dcat_extractor'
require_relative 'fdp_index'
require_relative 'champion_http_client'
require_relative 'fdp_index_registration'

class JSON::Ext::Generator::State
  # monkey patch due to incompatibilities between linkeddata gem and json-ld
  def except(*keys)
    # Convert to real Hash, drop keys, then reconstruct (safe since to_h exists)
    to_h.except(*keys)
  end
end

# The Algorithm class processes scoring algorithms defined in Google Spreadsheets,
# integrating with RDF data and external services to execute tests, process results,
# and generate semantic outputs.
class Algorithm
  include RDF

  # RDF Vocabulary for DCAT, as the built-in DCAT vocab does not recognize "version".
  DCAT = RDF::Vocabulary.new('http://www.w3.org/ns/dcat#')

  # RDF Vocabulary for FTR (FAIR Test Registry).
  FTR = RDF::Vocabulary.new('https://w3id.org/ftr#')

  # RDF Vocabulary for VIVO ontology.
  VIVO = RDF::Vocabulary.new('http://vivoweb.org/ontology/core#')

  # RDF Vocabulary for SIO (Semanticscience Integrated Ontology).
  SIO = RDF::Vocabulary.new('http://semanticscience.org/resource/')

  # RDF Vocabulary for DOAP (Description of a Project).
  DOAP = RDF::Vocab::DOAP

  # RDF Vocabulary for VCARD (vCard Ontology).
  VCARD = RDF::Vocab::VCARD

  # RDF Vocabulary for Dublin Core Terms.
  DC = RDF::Vocab::DC

  # RDF Vocabulary for PROV-O (Provenance Ontology).
  PROV = RDF::Vocab::PROV

  # Registration is a POST of {"clientUrl": "<DCAT record URL>"} to the FDP Index
  # proxy (Configuration.fdp_index_proxy, set by FDP_INDEX_PROXY).

  # Mapping of DCAT properties to RDF predicates for metadata extraction.
  # @return [Hash<Symbol, RDF::URI>] A frozen hash mapping property names to RDF predicates.
  PREDICATES = { title: DC.title,
                 version: DCAT.version,
                 description: DC.description,
                 endpointtDescription: DCAT.endpointDescription,
                 endpointURL: DCAT.endpointURL,
                 keyword: DCAT.keyword,
                 abbreviation: VIVO.abbreviation,
                 repository: DOAP.repository,
                 type: DC.type,
                 license: DC.license,
                 applicationArea: FTR.applicationArea,
                 isApplicableFor: FTR.isApplicableFor,
                 isImplementationOf: SIO['SIO_000233'], # points to benchmark
                 scoringFunction: FTR.scoringFunction, # points to google sheet
                 contactPoint: DCAT.contactPoint }.freeze

  # @!attribute calculation_uri
  #   @return [String] The URI of the Google Spreadsheet defining the algorithm.
  # @!attribute baseURI
  #   @return [String] The base URI for the application (default: 'https://w3id.org/FAIR-Champion').
  # @!attribute csv
  #   @return [Array<String>] Lines of the CSV data fetched from the Google Spreadsheet.
  # @!attribute algorithm_id
  #   @return [String] The unique identifier extracted from the Google Spreadsheet URI.
  # @!attribute algorithm_guid
  #   @return [String] The globally unique identifier for the algorithm (e.g., "#{baseURI}/algorithms/#{algorithm_id}").
  # @!attribute guid
  #   @return [String, nil] The GUID of the digital object to assess (optional if resultset is provided).
  # @!attribute resultset
  #   @return [String, nil] The JSON-LD result set from a previous test execution (optional if guid is provided).
  # @!attribute resultsetgraph
  #   @return [RDF::Graph] The RDF graph representation of the resultset.
  # @!attribute valid
  #   @return [Boolean] Indicates if the algorithm is valid (requires a Google Spreadsheet URI and either guid or resultset).
  # @!attribute metadata
  #   @return [RDF::Graph] The RDF graph containing metadata about the algorithm.
  # @!attribute graph
  #   @return [RDF::Graph] A general-purpose RDF graph for the algorithm (currently unused).
  # @!attribute tests
  #   @return [Array<Hash>] List of test configurations parsed from the CSV.
  # @!attribute benchmarkguid
  #   @return [String] The GUID of the benchmark the algorithm implements.
  # @!attribute conditions
  #   @return [Array<Hash>] List of conditions parsed from the CSV for evaluating test results.
  attr_accessor :calculation_uri, :baseURI, :csv, :algorithm_id, :algorithm_guid,
                :guid, :resultset, :resultsetgraph,
                :valid, :metadata, :graph, :tests,
                :benchmarkguid, :conditions

  # Initializes a new Algorithm instance by fetching configuration from a Google Spreadsheet.
  #
  # @param calculation_uri [String] The URI of the Google Spreadsheet containing algorithm configuration.
  # @param baseURI [String] The base URI for the application (default: 'https://w3id.org/FAIR-Champion').
  # @param guid [String, nil] The GUID of the digital object to assess (optional if resultset is provided).
  # @param resultset [String, nil] The JSON-LD result set from a previous test execution (optional if guid is provided).
  # @return [Algorithm] A new instance of the Algorithm class.
  # @raise [RuntimeError] If the spreadsheet's CSV export does not return 2xx.
  # @raise [HTTP::Error] If the spreadsheet cannot be reached at all.
  # @example
  #   algo = Algorithm.new(
  #     calculation_uri: 'https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w',
  #     guid: 'https://example.org/target/456'
  #   )
  def initialize(calculation_uri:, baseURI: Configuration.champion_base_url, guid: nil, resultset: nil)
    @calculation_uri = calculation_uri
    # baseURI is the public base of the Champion that owns this algorithm; it
    # is part of the algorithm's identifier, so never guess it.
    raise ArgumentError, 'baseURI is required (pass it, or set CHAMPION_BASE_URL)' if baseURI.to_s.strip.empty?

    @baseURI = baseURI.gsub(%r{/+$}, '')
    @guid = guid
    @resultset = resultset
    @resultsetgraph = RDF::Graph.new
    @graph = RDF::Graph.new # this seems to only be used for parsing incoming resultsets from other tools
    @metadata = RDF::Graph.new
    @tests = []
    @conditions = []
    @valid = false
    @benchmarkguid = ''
    # Must be a google docs template and either a guid to test or the inut from another tools resultset
    @valid = true if @calculation_uri =~ %r{docs\.google\.com/spreadsheets} && (guid || resultset)
    # spreadsheets  ---> /d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w

    # NOTA BENE
    @algorithm_id = @calculation_uri.match(%r{/spreadsheets/(\w/[^/]+)})[1] # d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w  (note the d/ !!)
    #  NOTA BENE!  This same match apears in _algo_list.erb, so if you change it here, change it there!

    @algorithm_guid = "#{@baseURI}/algorithms/#{algorithm_id}"
    # Transform the spreadsheet URL to CSV export format
    # https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w/edit?gid=0#gid=0
    calculation_uri = calculation_uri.sub(%r{/edit.*$}, '')
    calculation_uri = calculation_uri.sub(%r{/$}, '') # remove trailing slash also
    csv_url = "#{calculation_uri}/export?exportFormat=csv"
    # Google answers the export URL with a redirect, which the client follows
    warn "executing get on #{csv_url} with good headers"

    response = Champion::HTTPClient.get(
      csv_url,
      headers: {
        'User-Agent' => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36',
        'Accept' => 'text/csv, text/plain, application/octet-stream, */*',
        'Accept-Language' => 'en-US,en;q=0.9',
        'Referer' => 'https://docs.google.com/'
      }
    )
    warn "response is #{response.inspect}"
    raise "Could not fetch the algorithm spreadsheet #{csv_url}: #{response.status}" unless response.status.success?

    # Split CSV into lines to identify blocks
    @csv = response.to_s.encode('UTF-8', invalid: :replace, undef: :replace, replace: "\u{FFFD}").lines
  end

  # Processes the algorithm by loading configuration, running tests (if needed), and evaluating results.
  #
  # @return [Hash] A hash containing metadata, test results, narratives, resultset, and tested GUID.
  # @example
  #   algo = Algorithm.new(calculation_uri: 'https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w', guid: 'https://example.org/target/456')
  #   result = algo.process
  #   puts result[:narratives]
  def process
    load_configuration
    warn "\n\n\nABOUT TO RUN TESTS\n\n\n" unless resultset
    run_tests unless resultset # from-scratch or using the input resultset?
    # at this point, @resultset variable definitely exists, so now make it a graph to reduce future parsing time
    format = :jsonld
    safe_resultset = resultset.encode('UTF-8', invalid: :replace, undef: :replace, replace: "\u{FFFD}")
    begin
      resultsetgraph << RDF::Reader.for(format).new(StringIO.new(safe_resultset))
    rescue StandardError => e
      warn "Warning: error loading resultset into graph: #{e.message}"
    end

    # this is a special case where we need the target GUID as an independent piece of metadata
    testedguid = extract_target_from_resultset

    test_results = process_resultset
    # warn "\n\n\nTEST RESULTS ARE #{test_results.inspect}\n\n\n"
    narratives, guidances = evaluate_conditions(test_results)
    {
      metadata: metadata,
      test_results: test_results,
      narratives: narratives,
      resultset: resultset,
      testedguid: testedguid,
      guidances: guidances,
      tests: tests,
      conditions: @conditions, # weird that RuboCop doesn't like this variable name as a attr_accessor
      has_errors: test_results.each_value.any? { |result| result[:result] == 'error' }
    }
  end

  # Gathers metadata from the CSV and constructs an RDF graph.
  #
  # @return [RDF::Graph] The RDF graph containing the algorithm's metadata.
  # @raise [RuntimeError] If the CSV does not contain at least two empty lines.
  # @example
  #   algo = Algorithm.new(calculation_uri: 'https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w', guid: 'https://example.org/target/456')
  #   metadata = algo.gather_metadata
  #   puts metadata.dump(:turtle)
  def gather_metadata
    # Find separator lines (containing only commas, whitespace, or empty after strip)
    empty_line_indices = csv.each_with_index.select { |line, _| line.strip.gsub(/,+/, '').empty? }.map(&:last)

    # Ensure we have at least two empty lines to separate three blocks
    if empty_line_indices.size < 2
      raise 'Invalid CSV structure: Expected at least two empty lines to separate three blocks'
    end

    # Parse metadata block (rows 0 to first empty line, with header)
    metadata_csv = csv[2...empty_line_indices[1]].join # the first empty line is below the template  version, so we ignore it
    csv_data = CSV.parse(metadata_csv, headers: true)
    warn "\n\nTHE CSV DATA IS #{csv_data}\n\n"
    subject = RDF::URI.new(algorithm_guid)

    # metadata is an RDF__Graph
    csv_data.each do |row|
      warn "\n\nINSPECTING ROW \n #{row.inspect}\n\n"
      warn "dcat property #{row['DCAT Property']}"
      next if row['DCAT Property'].strip == 'isImplementationOf' && !@benchmarkguid = row['Value']

      # Process COntactPoint separately
      if row['DCAT Property'].strip == 'contactPoint'
        uniqid = Time.now.to_i
        contactnode = RDF::URI.new("urn:local:champion:contactpoint:#{uniqid}")
        predicate = PREDICATES[:contactPoint]
        metadata << RDF::Statement.new(subject, predicate, contactnode)
        metadata << RDF::Statement.new(contactnode, RDF.type, VCARD.Individual)
        metadata << RDF::Statement.new(contactnode, VCARD.hasEmail, RDF::Literal.new(row['Value']))
        next
      end

      predicate = PREDICATES[row['DCAT Property'].strip.to_sym]
      # warn "working with predicate #{predicate}"
      predicate ||= RDF::URI.new("urn:unknown_property:#{row['DCAT Property']}")
      value = row['Value']&.strip
      value = if value =~ %r{^https?://}
                RDF::URI.new(value)
              else
                RDF::Literal.new(value)
              end
      metadata << RDF::Statement.new(subject, predicate, value)
    end

    # Now get the Tests block
    test_csv = csv[(empty_line_indices[1] + 1)...empty_line_indices[2]].join # the first empty line is below the template  version, so we ignore it
    csv_data = CSV.parse(test_csv, headers: true)
    warn "\n\nTHE TEST DATA IS #{csv_data}\n\n"

    # Test referenes are part of the Algorithm DCAT
    # Look every test up in ONE exact query (each in all its equivalent forms),
    # preferring the form the spreadsheet itself uses.
    testids = csv_data.map { |row| row['Test GUID'].to_s.strip }
    forms = testids.to_h { |id| [id, self.class.equivalent_test_ids(id)] }
    registry = Champion::Core.new.get_tests_by_identifiers(forms.values.flatten).to_h { |t| [t.identifier, t] }
    @tests = csv_data.map do |row|
      testid = row['Test GUID'].to_s.strip
      registry_test = forms[testid].map { |form| registry[form] }.compact.first
      endpoint = registry_test&.endpoint
      title = registry_test&.title
      metric_url = registry_test&.benchmark_or_metric
      warn "No endpoint found for test #{testid}; the FDP index has no current record for it — the algorithm will still be registered, but this test's endpoint is unresolved" if endpoint.nil?
      {
        reference: row['Test Reference'].to_s.strip,
        name: testid,
        testid: testid,
        title: title,
        metric_url: metric_url,
        endpoint: endpoint,
        pass_weight: row['Pass Weight'].to_f,
        fail_weight: row['Fail Weight'].to_f,
        indeterminate_weight: row['Indeterminate Weight'].to_f,
        error_weight: row['Error Weight'].to_f # legacy sheets lack this column; nil.to_f defaults to 0.0
      }
    end
    warn "TESTS:  #{@tests.inspect}"

    metadata << RDF::Statement.new(subject, RDF.type, FTR.ScoringAlgorithm)
    metadata << RDF::Statement.new(subject, RDF.type, DCAT.DataService)
    metadata << RDF::Statement.new(subject, DC.identifier, subject)

    endpoint = "#{baseURI}/assess/algorithm/#{algorithm_id}"
    metadata << RDF::Statement.new(subject, DCAT.endpointDescription, RDF::URI.new(endpoint))
    metadata << RDF::Statement.new(subject, DCAT.endpointURL, RDF::URI.new(endpoint))
    metadata << RDF::Statement.new(subject, FTR.scoringFunction, RDF::URI.new(calculation_uri))

    # Finally, add the tests
    @tests.each do |t|
      metadata << RDF::Statement.new(subject, FTR.invokesTest, RDF::URI.new(t[:testid]))
    end

    metadata
  end

  # Parses the Google Spreadsheet CSV into metadata, tests, and conditions.
  #
  # @return [void]
  # @raise [RuntimeError] If the CSV does not contain at least two empty lines to separate metadata, tests, and conditions.
  # @example
  #   algo = Algorithm.new(calculation_uri: 'https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w', guid: 'https://example.org/target/456')
  #   algo.load_configuration
  #   puts algo.tests
  #   puts algo.conditions
  def load_configuration
    gather_metadata # sets value for @metadata

    empty_line_indices = csv.each_with_index.select { |line, _| line.strip.gsub(/,+/, '').empty? }.map(&:last)
    # Ensure we have at least two empty lines to separate three blocks
    if empty_line_indices.size < 2
      raise 'Invalid CSV structure: Expected at least two empty lines to separate three blocks'
    end

    # Parse conditions (remaining rows after empty row)
    # Parse conditions block (rows after second separator, with header)
    condition_csv = csv[(empty_line_indices[2] + 1)..-1].join
    csv_data = CSV.parse(condition_csv, headers: true)
    @conditions = csv_data.map do |row|
      {
        condition: row['Condition']&.strip,
        description: row['Description']&.strip,
        formula: row['Formula']&.strip,
        success: row['Success Message']&.strip,
        failure: row['Fail Message']&.strip,
        guidance: row['Guidance']&.strip
      }
    end

    # Store in RDF graph
    # build_rdf_graph
  end

  # Generates an RDF graph representing the benchmark score for the algorithm execution.
  #
  # @param output [Hash] The output from the #process method, containing metadata, test results, narratives, and resultset.
  # @param algorithmid [String] The unique identifier of the algorithm.
  # @return [RDF::Graph] An RDF graph containing the benchmark score and associated metadata.
  # @raise [RuntimeError] If no TestResultSet URI is found in the resultset graph.
  # @example
  #   algo = Algorithm.new(calculation_uri: 'https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w', guid: 'https://example.org/target/456')
  #   output = algo.process
  #   rdf_graph = algo.generate_execution_output_rdf(output: output, algorithmid: algo.algorithm_id)
  def generate_execution_output_rdf(output:, algorithmid:) # output is the object above here... with metadata, test results, narratives, and resultset
    benchmarkscore = RDF::Graph.new
    uniqid = Time.now.to_i
    # baseURI: this Champion's public base (CHAMPION_BASE_URL, e.g. https://w3id.org/FAIR-Champion)
    subject = RDF::URI.new("#{baseURI}/assess/algorithm/#{algorithmid}/result_#{uniqid}")
    activity = RDF::URI.new("#{baseURI}/assess/algorithm/#{algorithmid}/result_#{uniqid}/activity")
    benchmarkscore << RDF::Statement.new(subject, RDF.type, FTR.BenchmarkScore)
    benchmarkscore << RDF::Statement.new(subject, PROV.wasGeneratedBy, activity)
    benchmarkscore << RDF::Statement.new(activity, RDF.type, FTR.ScoringAlgorithmActivity)
    benchmarkscore << RDF::Statement.new(subject, PROV.value, RDF::Literal.new(0.99)) # I have no idea what a benchmark score should be...
    benchmarkscore << RDF::Statement.new(subject, FTR.log, RDF::Literal.new(output))
    benchmarkscore << RDF::Statement.new(subject, FTR.outputFromAlgorithm, RDF::URI.new(algorithm_guid))

    # need the id of the resultset object
    test_result_set_uri = nil
    type_predicate = RDF::URI('http://www.w3.org/1999/02/22-rdf-syntax-ns#type')
    test_result_set_type = RDF::URI('https://w3id.org/ftr#TestResultSet')

    resultsetgraph.query([nil, type_predicate, test_result_set_type]) do |statement|
      test_result_set_uri = statement.subject
      break # Assuming only one such URI
    end

    if test_result_set_uri
      warn "Found TestResultSet URI: #{test_result_set_uri}"
    else
      abort 'No TestResultSet URI found in the graph.'
    end

    benchmarkscore << RDF::Statement.new(subject, FTR.scoredTestResults, test_result_set_uri)
    benchmarkscore << resultsetgraph # add the resultset to the benchmarkscore graph object
    benchmarkscore # send back as RDF::Graph object
  end

  def register # initialize has already been called so all vars are full
    # algorithmfilenmae = algorithm_id.gsub("/", "__")
    # filename = "/cache/#{algorithmfilenmae}" # I need to know this exactly one time, to create the metadata when the object is not yet registered!

    # Store the mapping in a file
    # File.write(filename, { calculation_uri => algorithm_guid }.to_json)
    # warn 'Stored mapping'

    # POST {"clientUrl": "<DCAT record URL>"} to the FDP Index proxy
    # (Configuration.fdp_index_proxy, set by FDP_INDEX_PROXY)
    # get '/champion/algorithms/:algorithm'

    warn "client url is #{algorithm_guid}"
    warn Configuration.fdp_index_proxy

    # algorithm_guid resolves to this algorithm's DCAT record (served by Champion)
    Champion::FDPIndexRegistration.register(algorithm_guid) # => FDPIndexRegistration::Result
  end

  def self.retrieve_by_id(algorithm_id:)
    # Check if file exists
    # THE PROBLEM:  we cannot predict the Google Sheets URI, but we need it to create the object
    # so get it from the cache, or get it from the FDP Index
    # if File.exist?("/cache/#{algorithm_id}") # this is the first time it has been called, so need to get calculation_uri from cache
    #   # Read and parse the mapping
    #   warn 'RETRIEVING FROM CACHE'
    #   mapping = ::JSON.parse(File.read("/tmp/#{algorithm_id}"))
    #   calculation_uri, algorithm_guid = mapping.first

    #   #      File.delete("/tmp/#{algorithm_id}") if File.exist?("/tmp/#{algorithm_id}")

    #   warn "Retrieved: #{calculation_uri}, #{algorithm_guid}"
    #   calculation_uri
    # else
    # if that temp mapping file doesn't exist, then the data is in the FDP registry, so we can get it from there...
    #     query = <<EOQ
    #       PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
    #       PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
    #       PREFIX dqv: <http://www.w3.org/ns/dqv#>
    #       PREFIX dct: <http://purl.org/dc/terms/>
    #       PREFIX dcat: <http://www.w3.org/ns/dcat#>
    #       PREFIX sio: <http://semanticscience.org/resource/>
    #       PREFIX dpv: <http://www.w3.org/ns/dpv#>
    #       PREFIX ftr: <https://w3id.org/ftr#>
    #       SELECT distinct ?identifier ?scoringfunction WHERE {
    #         ?subject a <https://w3id.org/ftr#ScoringAlgorithm> ;
    #           dct:identifier ?identifier ;
    #           ftr:scoringFunction ?scoringfunction .
    #           FILTER(CONTAINS(str(?identifier), "/champion/"))
    #           FILTER(CONTAINS(str(?identifier), "#{algorithm_id}"))
    #       }#{' '}
    # EOQ

    #       warn "query is #{query}"
    #       endpoint = SPARQL::Client.new(Configuration.fdp_index_sparql)

    #       begin
    #         # Execute the query
    #         results = endpoint.query(query)
    #         warn "results:   #{results.inspect}"
    #         return false unless results.first

    #         solution = results.first
    #         warn "solution:   #{solution.inspect}"

    #         solution[:scoringfunction].to_s # this is the calculation_uri requried to initialize the object
    #       end
    # end
    # inthe end just hard-code the algorithm id as a google id.  We can create a more sophisticated approach alter
    "https://docs.google.com/spreadsheets/#{algorithm_id}"
  end

  # Run tests and collect results
  def run_tests
    # incoming data structure
    # @tests = csv_data.map do |row|
    # {
    #   reference: row['Test Reference'],
    #   name: row['Test GUID'],
    #   testid: row['Test GUID'],
    #   endpoint: c.get_test_endpoint_for_testid(testid: row['Test GUID']),
    #   pass_weight: row['Pass Weight'].to_f,
    #   fail_weight: row['Fail Weight'].to_f,
    #   indeterminate_weight: row['Indeterminate Weight'].to_f,
    #   error_weight: row['Error Weight'].to_f
    # }
    # get the endpoints for the tests
    endpoints = @tests.map { |test| { testid: test[:testid], endpoint: test[:endpoint] } }
    c = Champion::Core.new
    # resultset is an instance attribute, so set it here
    @resultset = c.execute_on_endpoints(subject: guid, endpoints: endpoints, bmid: benchmarkguid) # ResultSet is the shared datastructure in the IF
    # resultset is jsonld
  end

  def process_resultset
    # warn "RESULT SET", result_set, "\n\n"
    # Result Set is a  JSON LD String

    # two possibilities - the resultset is created by us, and all tests match the tests in the load_configuration
    # or it was passed to us from another app
    # either way, extract the test IDs from the resultset object
    # ....no.... this isn't necessary... if they aren't in the algorithm, then we cant deal with them anyway!
    # @resultset_testids = extract_tests_from_resultset

    results = {}
    @tests.each do |test| # the tests defined in the algorithm
      passfail, log = parse_single_test_response(testid: test[:name]) # extract result for THAT test from the restul-set
      results[test[:reference]] = if passfail # if there's a value, then the test existed
                                    {
                                      log: log,
                                      result: passfail,
                                      weight: case passfail
                                              when 'pass' then test[:pass_weight]
                                              when 'fail' then test[:fail_weight]
                                              when 'indeterminate' then test[:indeterminate_weight]
                                              when 'error' then test[:error_weight]
                                              else 0.0
                                              end
                                    }
                                  else # the resultset didn't contain that test... so we will give it an "indeterminate"
                                    {
                                      log: log,
                                      result: 'indeterminate (result data not found)',
                                      weight: test[:indeterminate_weight]
                                    }
                                  end
    end
    results
  end

  # Pairs of [deployment URL prefix, persistent identifier prefix] that name
  # the same tests. A transition table for the move of test identifiers to
  # w3id: algorithm spreadsheets and test results may use either form until
  # every spreadsheet and test has moved. More specific prefixes first.
  TEST_ID_EQUIVALENTS = [
    ['https://tests.ostrails.eu/community-tests/', 'https://w3id.org/FAIR_Tests/community-tests/'],
    ['https://tests.ostrails.eu/tests/', 'https://w3id.org/FAIR_Tests/']
  ].freeze

  # Every form of a test identifier that names the same test.
  #
  # @param testid [String] e.g. https://tests.ostrails.eu/tests/fc_metadata_protocol
  # @return [Array<String>] the identifier itself first, then its equivalent
  #   (e.g. https://w3id.org/FAIR_Tests/fc_metadata_protocol), if any
  def self.equivalent_test_ids(testid)
    id = testid.to_s.strip
    TEST_ID_EQUIVALENTS.each do |deployed, persistent|
      return [id, persistent + id.delete_prefix(deployed)] if id.start_with?(deployed)
      return [id, deployed + id.delete_prefix(persistent)] if id.start_with?(persistent)
    end
    [id]
  end

  def parse_single_test_response(testid:)
    # warn 'GRAPH:', graph.dump(:turtle), "\n\n"
    # <urn:fairtestoutput:2152d30f-516c-43da-b647-4f4726c33fbb> a <https://w3id.org/ftr#TestResult>;
    #   ftr:outputFromTest <https://tests.ostrails.eu/tests/fc_metadata_includes_license> ;  # mandatory
    #   prov:value "pass"@en;
    warn "looking for id #{testid}"
    prov = RDF::Vocab::PROV
    ftr = RDF::Vocabulary.new('https://w3id.org/ftr#')
    # The spreadsheet and the test result may name the same test in different
    # (equivalent) forms during the move to persistent identifiers.
    test_uris = self.class.equivalent_test_ids(testid).map { |id| RDF::URI.new(id) }

    solutions = test_uris.flat_map do |test_uri|
      RDF::Query.execute(@resultsetgraph) do
        pattern [:result, RDF.type, ftr.TestResult]
        pattern [:result, ftr.outputFromTest, test_uri] # <-- mandatory link, reliable across all test frameworks
        pattern [:result, prov.value, :value]
      end.to_a
    end

    warn "SOLUTIONS for <#{testid}>", solutions.inspect, "\n"

    # Normalise the value (strips language tag if present, e.g. "pass@en" → "pass")
    passfail = solutions.map do |solution|
      lit = solution[:value]
      value_str = lit.respond_to?(:value) ? lit.value : lit.to_s
      value_str.downcase.strip
    end.uniq

    if passfail.empty?
      warn "no score found for test #{testid}"
      return false
    elsif passfail.size > 1
      warn 'Warning: Multiple scores found. Returning only the first one.'
    end

    log = 'no log found'
    begin
      # LOG is optional, but if it exists, it can be helpful for debugging, so we add it to the metadata of the test result
      logsolutions = test_uris.flat_map do |test_uri|
        RDF::Query.execute(@resultsetgraph) do
          pattern [:result, RDF.type, ftr.TestResult]
          pattern [:result, ftr.outputFromTest, test_uri]
          pattern [:result, ftr.log, :log]
        end.to_a
      end
      log = logsolutions.first[:log].to_s
    rescue StandardError
      warn 'no log found'
    end

    [passfail.first, log]
  end

  # def extract_tests_from_resultset
  #   warn "extract tests from resultset"

  #   format = :jsonld
  #   graph = RDF::Graph.new
  #   graph << RDF::Reader.for(format).new(resultset)
  #   ftr = RDF::Vocabulary.new('https://w3id.org/ftr#')
  #   # warn 'PROV: ', prov.inspect, "\n\n"
  #   # warn 'FTR: ', ftr.inspect, "\n\n"
  #   solutions = RDF::Query.execute(graph) do
  #     pattern [:result, RDF.type, ftr.TestResult]
  #     pattern [:result, ftr.outputFromTest, :test]
  #     pattern [:test, RDF.type, ftr.Test]
  #     pattern [:test, RDF::Vocab::DC.identifier, :testid]
  #   end
  #   warn 'SOLUTIONS to find the tests in a TestResult ', solutions.inspect, "\n"

  #   testids = solutions.map { |solution| solution[:testid].to_s }.uniq
  #   raise 'no tests found in the resultset... which is very odd!' if passfail.empty?

  #   testids
  # end

  def extract_target_from_resultset
    warn 'extract target from resultset'
    format = :jsonld
    graph = RDF::Graph.new
    safe_resultset = resultset.encode('UTF-8', invalid: :replace, undef: :replace, replace: "\u{FFFD}")
    graph << RDF::Reader.for(format).new(StringIO.new(safe_resultset))
    ftr = RDF::Vocabulary.new('https://w3id.org/ftr#')
    prov = RDF::Vocab::PROV

    solutions = RDF::Query.execute(graph) do
      pattern [:result, RDF.type, ftr.TestExecutionActivity]
      pattern [:result, prov.used, :target]
      # pattern [:target, RDF.type, prov.Entity]
      pattern [:target, RDF::Vocab::DC.identifier, :testedguid]
    end
    warn 'SOLUTIONS to find the tested target in a TestResultSet ', solutions.inspect, "\n"

    guids = solutions.map { |solution| solution[:testedguid].to_s }.uniq # should return a list of one... hopefully!
    raise "no tested guid found in the resultset #{guids.inspect}... which is very odd!" if guids.empty?

    guids.first # can be only one
  end

  # Evaluate conditions and generate narratives
  def evaluate_conditions(test_results)
    # results[T1] = {
    #   result: "pass",
    #   weight: 10
    # } ...

    narratives = []
    guidances = []
    @conditions.each do |condition|
      # {
      #   condition: row['Condition'],
      #   description: row['Description'],
      #   formula: row['Formula'],
      #   success: row['Success Message'],
      #   failure: row['Fail Message'],
      #   guidance: row['Guidance']
      # }

      formula = condition[:formula]
      variables = {}
      @tests.each do |test|
        #         {
        #   reference: row['Test Reference'],  # e.g. T1
        #   name: row['Test GUID'],
        #   testid: row['Test GUID'],
        #   endpoint: get_test_endpoint_for_testid(testid: row['Test GUID']),
        #   pass_weight: row['Pass Weight'].to_f,
        #   fail_weight: row['Fail Weight'].to_f,
        #   indeterminate_weight: row['Indeterminate Weight'].to_f,
        #   error_weight: row['Error Weight'].to_f
        # }
        result = test_results[test[:reference]]
        variables.merge!(test[:reference] => result[:weight].to_s) # e.g. "T1" => 10
      end

      begin
        calculator = Dentaku::Calculator.new
        # Evaluate the formula (e.g., "A1 + B1 > 1.0")
        # test_values is a hash like { "T1" => 7, "T2" => 5, "T3" => true, ... }
        warn "testing #{formula} with variables #{variables.inspect}"
        is_met = calculator.evaluate(formula, variables)
      rescue Dentaku::UnboundVariableError, Dentaku::ParseError, Dentaku::ZeroDivisionError => e
        # Handle gracefully for user feedback
        narratives << "Invalid formula #{formula}: #{e.message}"
      end

      begin
        # I DON'T LIKE THIS... it should be a hash to ensure alignment of narrative with guidance
        # TODO
        narratives << if is_met
                        condition[:success]
                      else
                        condition[:failure]
                      end
        guidances << if is_met
                       [] # guidance is only necessary on failure
                     else
                       parse_input_string(condition[:guidance]) # add guidance block [URL, string] in case of failure
                     end
      rescue StandardError => e
        narratives << "There was a problem solving for #{formula} with variables #{variables.inspect} #{e}; "
      end
    end
    [narratives, guidances]
  end

  def parse_input_string(input_string)
    return [nil, nil] unless input_string

    # Remove outer brackets
    begin
      content = input_string.strip[1..-2]

      # Regex to match [url, "title"] pairs
      pattern = %r{\[(https?://[^,\]]+),\s*"([^"]*)"\]}

      # Find all matches
      matches = content.scan(pattern)

      result = []
      matches.each do |url, title|
        # Validate URL
        if valid_url?(url.strip)
          result << [url.strip, title.strip]
        else
          puts "Skipping invalid URL: #{url}"
          result << ['', 'malformed guidance string, unable to parse']
        end
      end
    rescue StandardError
      result << ['', 'malformed guidance string, unable to parse'] # if there's an error parsing the guidance, we don't want to break the whole algorithm, so we just return a placeholder guidance
    end
    result
  end

  def valid_url?(url)
    uri = ::URI.parse(url)
    uri.is_a?(::URI::HTTP) || uri.is_a?(::URI::HTTPS)
  rescue ::URI::InvalidURIError
    false
  end

  # get all algorithms
  def self.list
    algossquery = <<EOQ
      PREFIX rdf: <http://www.w3.org/1999/02/22-rdf-syntax-ns#>
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      PREFIX dqv: <http://www.w3.org/ns/dqv#>
      PREFIX dct: <http://purl.org/dc/terms/>
      PREFIX dcat: <http://www.w3.org/ns/dcat#>
      PREFIX sio: <http://semanticscience.org/resource/>
      PREFIX dpv: <http://www.w3.org/ns/dpv#>
      PREFIX ftr: <https://w3id.org/ftr#>
      SELECT ?identifier (SAMPLE(?title) AS ?title) (SAMPLE(?description) AS ?description)
             (SAMPLE(?endpoint) AS ?endpoint) (SAMPLE(?calculation_uri) AS ?calculation_uri)
             (SAMPLE(?openapi) AS ?openapi) (GROUP_CONCAT(DISTINCT ?objects; separator=", ") AS ?objects)
             (GROUP_CONCAT(DISTINCT ?domain; separator=", ") AS ?domains) (SAMPLE(?benchmark) AS ?benchmark)
      WHERE {
        ?subject a <https://w3id.org/ftr#ScoringAlgorithm> ;
            dct:title ?title ;
            dct:description ?description ;
            dct:identifier ?identifier ;
            dcat:endpointDescription ?openapi ;
            dcat:endpointURL ?endpoint .
        OPTIONAL { ?subject ftr:isApplicableFor ?objects }
        OPTIONAL { ?subject ftr:applicationArea ?domain }
        OPTIONAL { ?subject sio:SIO_000233 ?benchmark }
        OPTIONAL { ?subject ftr:scoringFunction ?calculation_uri}
      }
      GROUP BY ?identifier
EOQ

    results = Champion::FDPIndex.query(algossquery)

    results.map do |solution|
      solution.bindings.transform_values(&:to_s)
    end
    # warn alltests.to_json
  end

  # Function to generate OpenAPI spec for the assess algorithm endpoint
  # @param base_url [String] public base URL of this Champion (see Configuration.champion_base_url)
  def self.generate_assess_algorithm_openapi(algorithmid:, base_url:)
    {
      openapi: '3.0.3',
      info: {
        title: 'Champion Benchmark Algorithm Execution API',
        description: 'API specification for assessing a specific benchmark over a digital object',
        version: '1.0.0'
      },
      servers: [
        { url: base_url.to_s.sub(%r{/+\z}, '') }
      ],
      paths: {
        "/assess/algorithm/#{algorithmid}": {
          post: {
            summary: 'Execute algorithm assessment',
            parameters: [
              {
                name: 'algorithmid',
                in: 'path',
                required: true,
                schema: {
                  type: 'string'
                },
                description: 'The ID of the algorithm, embedded in the URL path (e.g., /assess/algorithm/my_algo_id).'
              }
            ],
            requestBody: {
              required: true,
              content: {
                'application/json': {
                  schema: {
                    type: 'object',
                    properties: {
                      guid: {
                        type: 'string',
                        description: 'GUID for the assessment (optional if resultset is provided).'
                      },
                      resultset: {
                        type: 'string',
                        description: 'Result set data for the assessment (optional if guid is provided).'
                      }
                    },
                    description: "At least one of 'guid' or 'resultset' must be provided."
                  }
                },
                'multipart/form-data': {
                  schema: {
                    type: 'object',
                    properties: {
                      file: {
                        type: 'string',
                        format: 'binary',
                        description: 'Uploaded file containing the result set.'
                      }
                    },
                    description: 'A file containing the result set data.'
                  }
                }
              }
            },
            responses: {
              '200': {
                description: 'Returns algorithm execution result',
                content: {
                  'text/html': {
                    schema: {
                      type: 'string'
                    }
                  },
                  'application/json': {
                    schema: {
                      type: 'object'
                    }
                  },
                  'application/ld+json': {
                    schema: {
                      type: 'object'
                    }
                  }
                }
              },
              '400': {
                description: 'Missing required input (GUID, ResultSet, or file)',
                content: {
                  'text/html': {
                    schema: {
                      type: 'string'
                    }
                  }
                }
              },
              '404': {
                description: 'Invalid algorithm ID',
                content: {
                  'text/html': {
                    schema: {
                      type: 'string'
                    }
                  }
                }
              },
              '406': {
                description: 'Invalid data provided',
                content: {
                  'text/html': {
                    schema: {
                      type: 'string'
                    }
                  }
                }
              },
              '500': {
                description: 'Server error during processing',
                content: {
                  'text/html': {
                    schema: {
                      type: 'string'
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  end
end

# Build RDF graph for semantic representation
# not sure this is useful....??
# def build_rdf_graph
#   algo = RDF::URI.new(@calculation_uri)
#   graph << [algo, RDF.type, RDF::URI.new('https://w3id.org/ftr#Algorithm')]
#   metadata.each do |key, value|
#     graph << [algo, RDF::URI.new("http://example.org/#{key}"), value]
#   end

#   tests.each do |test|
#     # reference: row['Test Reference'],
#     # name: row['Test GUID'],
#     # testid: row['Test GUID'],
#     # endpoint: get_test_endpoint_for_testid(testid: row['Test GUID'])
#     # pass_weight: row['Pass Weight'].to_f,
#     # fail_weight: row['Fail Weight'].to_f,
#     # indeterminate_weight: row['Indeterminate Weight'].to_f

#     test_uri = RDF::URI.new(test[:testid])
#     graph << [test_uri, RDF.type, RDF::URI.new('http://example.org/Test')]
#     graph << [test_uri, RDF::URI.new('http://example.org/reference'), test[:reference]]
#     graph << [test_uri, RDF::URI.new('http://example.org/identifier'), test[:name]]
#     graph << [test_uri, RDF::URI.new('http://example.org/endpoint'), test[:endpoint]]
#     graph << [test_uri, RDF::URI.new('http://example.org/passWeight'), test[:pass_weight]]
#     graph << [test_uri, RDF::URI.new('http://example.org/failWeight'), test[:fail_weight]]
#     graph << [test_uri, RDF::URI.new('http://example.org/indeterminateWeight'), test[:indeterminate_weight]]
#     graph << [algo, RDF::URI.new('http://example.org/hasTest'), test_uri]
#   end
# end
