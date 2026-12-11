require 'erb'
require 'stringio'

module Champion
  class ChampionApp < Sinatra::Base
    # Retry-After hint (seconds) sent with a 503 when a downstream service fails.
    DOWNSTREAM_RETRY_AFTER_SECONDS = 120

    # Assessment endpoint of the harvest-only test, by its persistent identifier.
    HARVEST_ONLY_TEST_ENDPOINT = 'https://w3id.org/FAIR_Tests/assess/test/fc_harvest_only'.freeze

    # Configures Sinatra routes and settings for the Champion application, handling
    # test listings, algorithm registration, display, and assessment execution.
    # @note This file assumes a Sinatra application context and depends on Algorithm and Champion::Core classes.
    def self.set_routes
      puts "Calling set_routes at #{Time.now}"
      # Sets the server timeout to 180 seconds.
      set :server_settings, timeout: 180
      # Sets the public folder for static assets.
      set :public_folder, File.join(__dir__, '../public')

      # Allows binding to all network interfaces.
      set :bind, '0.0.0.0'
      # Sets the views directory for ERB templates.
      set :views, File.join(File.dirname(__FILE__), '..', 'views')

      # Configures template engines for different content types.
      set :template_engines, {
        html: [:erb],
        all: [:erb],
        json: []
      }

      # CORS preflight
      options '*' do
        response.headers['Access-Control-Allow-Origin'] = '*'
        response.headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS'
        response.headers['Access-Control-Allow-Headers'] = 'Content-Type, Authorization, Accept'
        halt 200
      end

      before do
        response.headers['Access-Control-Allow-Origin'] = '*'
        response.headers['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS'
        response.headers['Access-Control-Allow-Headers'] = 'Content-Type, Authorization, Accept'
      end

      # In development, Sinatra's debug page would otherwise pre-empt the
      # handler below, hiding the 503 that production clients actually get.
      set :show_exceptions, :after_handler if development?

      # A service Champion depends on (currently the FDP Index) failed: report
      # it as that service's fault (503), not as a Champion internal error (500).
      error Champion::DownstreamServiceError do
        failure = env['sinatra.error']
        status 503
        headers 'Retry-After' => DOWNSTREAM_RETRY_AFTER_SECONDS.to_s
        message = "Champion could not complete this request because a service it depends on, " \
                  "the #{failure.service}, failed or could not be reached. This is not a fault in " \
                  'Champion itself; please try again later.'
        if request.preferred_type('text/html', 'application/json', 'application/ld+json').to_s =~ /json/
          content_type :json
          { error: 'Downstream service unavailable',
            message: message,
            service: failure.service,
            service_endpoint: failure.service_endpoint,
            detail: failure.detail }.to_json
        else
          content_type :html
          detail = Rack::Utils.escape_html(failure.detail)
          erb :error, locals: { message: "#{message} (#{failure.service} reported: #{detail})" }
        end
      end

      # Champion's own overall cap on simultaneous calls to a test server
      # (TestHostLimiter) stayed full: ask the client to come back later.
      error Champion::TestHostLimiter::Busy do
        busy = env['sinatra.error']
        status 503
        headers 'Retry-After' => DOWNSTREAM_RETRY_AFTER_SECONDS.to_s
        if request.preferred_type('text/html', 'application/json', 'application/ld+json').to_s =~ /json/
          content_type :json
          { error: 'Test server busy', message: busy.message, test_host: busy.host }.to_json
        else
          content_type :html
          erb :error, locals: { message: Rack::Utils.escape_html(busy.message) }
        end
      end

      # Redirects requests to the Champion API specification.
      # @return [void] Redirects to '/champion/championAPI.yaml' with a 307 status.
      # @example
      #   # GET /champion/api/
      get %r{/champion/api/?} do
        redirect '/champion/championAPI.yaml', 307
      end

      # Renders the Champion homepage.
      # @return [String] The rendered ERB template for the homepage.
      # @example
      #   # GET /champion/
      get %r{/champion/?} do
        halt erb :homepage
      end

      # ###########################################  TESTS
      # ###########################################  TESTS
      # ###########################################  TESTS

      # do this first, and then the other paths to avoid conflicts with the dynamic testid path
      get '/champion/tests/new' do
        redirect '/champion/tests/new/', 307
      end
      get '/champion/tests/new/', provides: %i[html] do
        halt erb :newtest, layout: :newtest_layout
      end
      post '/champion/tests/new' do
        if params[:test_turtle] # for calls from the Web form
          dcat = params[:test_turtle]
        else
          payload = JSON.parse(request.body.read)
          dcat = payload['test_turtle']
        end
        if dcat.to_s.strip.empty?
          render_error(400, "test_turtle (the URL of your test's DCAT record) is required")
        end
        c = Champion::Core.new
        @result = c.register_test(test_turtle: dcat) # FDPIndexRegistration::Result
        status registration_status(@result)

        request.accept.each do |type|
          case type.to_s
          when 'text/html'
            content_type :html
            halt erb :newtest_output, layout: :newtest_layout
          when 'text/json', 'application/json', 'application/ld+json'
            content_type :json
            halt @result.to_h.to_json
          end
        end
        error 406
      end

      # Redirects requests for '/champion/tests' to '/champion/tests/'.
      # @return [void] Redirects to '/champion/tests/' with a 301 status.
      get '/champion/tests' do
        redirect '/champion/tests/', 301
      end

      # Lists all tests, supporting multiple formats.
      # @return [String] HTML, JSON, or JSON-LD representation of the test list.
      # @example
      #   # GET /champion/tests/
      #   # Returns HTML list or JSON/JSON-LD data
      get '/champion/tests/', provides: [:html, :json, 'application/ld+json'] do
        keyword = params['keyword'] || nil

        c = Champion::Core.new
        @tests = c.get_tests # returns array of Champion::Test objects
        if keyword
          keyword = keyword.downcase
          @tests = @tests.select do |test|
            test.title&.downcase&.include?(keyword) ||
              test.description&.downcase&.include?(keyword)
          end
          # puts "Tests: #{@tests.inspect}"
        end
        case content_type
        when %r{text/html}
          halt erb :listtests_output, layout: :listtests_layout
        when %r{application/json}
          halt @tests.map(&:to_h).to_json
        else
          error 406
        end
      end

      # Displays a specific test by its ID, supporting multiple formats.
      # @param testid [String] The identifier of the test to display.
      # @return [String] HTML, JSON, or JSON-LD representation of the test.
      # @example
      #   # GET /champion/tests/test1
      #   # Returns HTML or JSON/JSON-LD data for test1
      get '/champion/tests/:testid', provides: [:html, :json, 'application/ld+json'] do
        testid = params[:testid]
        warn 'getting testid', testid

        c = Champion::Core.new
        @tests = c.get_tests(testid: testid)
        # warn 'got ', @tests.inspect

        case content_type
        when %r{text/html}
          halt erb :listtests_output, layout: :listtests_layout
        else
          halt 404, { error: "No test named #{testid} is registered in the FDP Index" }.to_json if @tests.empty?

          halt @tests.first.to_json
        end
      end

      post '/champion/tests' do
        redirect '/champion/tests/', 307
      end

      # register a new test in the registry
      post '/champion/tests/' do
        if params[:openapi] # for calls from the Web form
          api = params[:openapi]
        else
          payload = JSON.parse(request.body.read)
          api = payload['openapi']
        end
        c = Champion::Core.new
        testid = c.add_test(api: api)
        warn 'testid', testid
        # this line retrieves the single new test from the database into the expected structure
        _status, _headers, body = call env.merge('PATH_INFO' => "/champion/tests/#{testid}", 'REQUEST_METHOD' => 'GET',
                                                 'HTTP_ACCEPT' => request.accept.first.to_s)
        warn 'testid', env.inspect
        @result = body.join # body is an array of strings, we want a single string for the view
        request.accept.each do |type|
          case type.to_s
          when 'text/html'
            content_type :html
            halt :newtest_output, layout: :newtest_layout
          when 'text/json', 'application/json', 'application/ld+json'
            content_type :json
            halt body
          end
        end
        error 406
      end
      post '/champion/harvest_only' do
        # Persistent identifier for the harvest-only test; w3id redirects (307)
        # to wherever the test is currently deployed.
        endpoint = HARVEST_ONLY_TEST_ENDPOINT
        if request.content_type == 'application/json'
          begin
            body = request.body.read # to see it!
            body = JSON.parse(body)
            if body.is_a?(Hash) && body['resource_identifier']
              resource_identifier = body['resource_identifier'].strip
            else
              error 406, 'invalid content'
            end
          rescue JSON::ParserError => e
            render_error(400, "Invalid JSON body before rewrite #{body}: #{e.message}")
          end
        else
          error 406, 'Invalid content - must be JSON {resource_identifier: ...  }'
        end
        unless resource_identifier && resource_identifier != ''
          halt 400,
               { error: 'Missing resource_identifier' }.to_json
        end

        core = Champion::Core.new
        # Reuse the original method — this is the key part you pointed out
        raw_output = core.proxy_test(
          endpoint: endpoint,
          resource_identifier: resource_identifier
        )

        content_type :json
        halt raw_output # raw JSON-LD string
      end

      post '/champion/test-execution-proxy' do
        endpoint = params[:endpoint]
        halt 400, { error: 'Missing endpoint' }.to_json unless endpoint && endpoint.strip != ''

        submission_mode = params[:submission_mode] || 'guid'

        # ────────────────────────────────────────────────
        # Prepare arguments for Champion::Core#proxy_test
        # ────────────────────────────────────────────────

        core = Champion::Core.new

        if submission_mode == 'metadata_file'
          # Multipart file upload path

          file = params[:metadata_file] || params[:file] # Accept either name from your form
          halt 400, { error: 'No metadata file uploaded' }.to_json unless file && file[:tempfile] && file[:filename]

          # Basic validation: filename should end with .json, content-type json-ish
          unless file[:filename].to_s.downcase.end_with?('.json') || file[:type] =~ /json/i
            halt 400, { error: 'File should be a JSON file (e.g. ro-crate-metadata.json)' }.to_json
          end

          # Optional: read and validate JSON early (prevents sending invalid data upstream)
          begin
            metadata_content = file[:tempfile].read
            JSON.parse(metadata_content) # raises if not valid JSON
          rescue JSON::ParserError
            halt 400, { error: 'Uploaded file is not valid JSON' }.to_json
          end

          # Forward as multipart/form-data with the exact field name 'file'
          # (the client sets the multipart Content-Type and boundary itself)
          upload = ::HTTP::FormData::File.new(StringIO.new(metadata_content),
                                              filename: file[:filename],
                                              content_type: file[:type] || 'application/json')

          headers = {
            'Accept' => 'application/json, application/ld+json',
            'User-Agent' => 'Champion-Test-Proxy/1.0'
          }

          # Forward Authorization if present (as per YAML: optional header for private mode)
          if env['HTTP_AUTHORIZATION'] && env['HTTP_AUTHORIZATION'].strip != ''
            headers['Authorization'] = env['HTTP_AUTHORIZATION']
          end

          begin
            # Any upstream status (including 4xx/5xx) is passed back to the caller as-is
            response = Champion::TestHostLimiter.with_slot(endpoint) do # overall cap per test host
              Champion::HTTPClient.post(endpoint, form: { file: upload }, headers: headers)
            end
            raw_output = response.to_s
            raw_output = '{}' if raw_output.empty? && !response.status.success?
            status response.code
          rescue Champion::TestHostLimiter::Busy
            raise # answered with 503 + Retry-After by the error handler
          rescue StandardError => e
            halt 500, { error: "Failed to submit to remote API: #{e.message}" }.to_json
          end
        else
          # ────────────────────────────────────────────────
          # Classic GUID / resource_identifier path
          # ────────────────────────────────────────────────
          resource_identifier = params[:resource_identifier]&.strip
          unless resource_identifier && resource_identifier != ''
            halt 400,
                 { error: 'Missing resource_identifier' }.to_json
          end

          # Reuse the original method — this is the key part you pointed out
          raw_output = core.proxy_test(
            endpoint: endpoint,
            resource_identifier: resource_identifier
          )
        end

        # At this point we have raw_output (string) — same as original route

        # ────────────────────────────────────────────────
        # Parse & prepare for view (same as original)
        # ────────────────────────────────────────────────

        begin
          @result = raw_output
          @testresult = Champion::TestResult.test_output_parser(output: @result)

          raise 'Test execution data not found or invalid' unless @testresult.is_a?(Champion::TestResult)

          # If we got here → parsing succeeded

          # Decide response format
          request.accept.each do |type|
            case type.to_s
            when %r{text/html} || %r{application/xhtml+xml}
              content_type :html

              # # Populate instance variables your :testresult ERB expects
              # # (adjust names if your template uses different ones)
              # @graph          = @testresult.graph          # assuming it has this
              # #@test_execution = @testresult.execution # or find via @graph
              # @test           = @testresult.test
              # @test_result    = @testresult.result
              # @result_value   = @testresult.result_value   # or however you access it

              # If you still need the manual find logic as fallback:
              # data = begin
              #   JSON.parse(@result)
              # rescue StandardError
              #   {}
              # end
              # @test_execution ||= data.dig('@graph')&.find { |g| g['@type'] == 'ftr:TestExecutionActivity' }
              # ... etc.

              halt erb :testresult
            when %r{application/json} || %r{application/ld+json} || %r{text/json}
              content_type :json
              halt @result # raw JSON-LD string

            else
              # fallback
            end
          end

          # No acceptable type
          error 406
        rescue JSON::ParserError, StandardError => e # rubocop:disable Lint/ShadowedException
          # This is where your "undefined method `value' for nil" was probably coming from
          # → safer handling now
          status 500
          content_type :json
          { error: "Result parsing failed: #{e.message}", raw_output: raw_output[0..500] }.to_json
        end
      end

      # ###########################################  ALGORITHMS
      # ###########################################  ALGORITHMS
      # ###########################################  ALGORITHMS

      # Renders a form for registering a new algorithm.
      # @return [String] The rendered ERB template for algorithm registration.
      # @example
      #   # GET /champion/algorithms/new
      get '/champion/algorithms/new' do
        halt erb :algorithm_register, layout: :algorithm_register_layout
      end

      # Registers a new algorithm using a provided calculation URI.
      # @param calculation_uri [String] The Google Spreadsheet URI for the algorithm.
      # @return [void] Redirects to the algorithm display page after registration.
      # @raise [Sinatra::BadRequest] If the calculation URI is invalid.
      # @note Includes a 10-second sleep to allow FDP index ingestion; consider replacing with retry logic post-review.
      # @example
      #   # POST /champion/algorithms/new
      #   # Form data: calculation_uri=https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
      post '/champion/algorithms/new' do
        calculation_uri = params['calculation_uri']
        unless calculation_uri =~ %r{docs\.google\.com/spreadsheets}
          render_error(400,
                       'Invalid calculation URI; must be a Google Spreadsheet URL')
        end
        warn "registering #{calculation_uri}"
        algorithm = Algorithm.new(calculation_uri: calculation_uri, guid: 'http://example.org/mock', # mock is replaced when object is finished
                                  baseURI: champion_base_url)
        result = algorithm.register # waits for the FDP Index's verdict
        display = "/champion/algorithms/#{algorithm.algorithm_id}/display"
        redirect to(display), 302 if result.outcome == :accepted

        # Warnings, a rejection, or no verdict yet: tell the person what happened.
        status registration_status(result)
        halt erb(:registration_result, layout: :algorithm_register_layout,
                                       locals: { result: result, display_path: result.outcome == :rejected ? nil : display })
      end

      # Displays a specific algorithm’s metadata in HTML format.
      # @param algorithmid [String] The identifier of the algorithm.
      # @return [String] The rendered ERB template for algorithm display.
      # @raise [Sinatra::NotFound] If the algorithm ID is not found.
      # @example
      #   # GET /champion/algorithms/u/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w/display
      get '/champion/algorithms/*/display', provides: [:html] do
        algorithmid = params[:splat].first
        algorithm = fetch_algorithm(algorithmid)
        @dcat = algorithm.gather_metadata
        halt erb :algorithm_display, layout: :algorithm_layout
      end

      # Lists all registered algorithms, supporting multiple formats.
      # @return [String] HTML, JSON, or JSON-LD representation of the algorithm list.
      # @example
      #   # GET /champion/algorithms/
      #   # Returns HTML list or JSON/JSON-LD data
      get %r{/champion/algorithms/?}, provides: [:html, :json, 'application/ld+json'] do
        keyword = params['keyword'] || nil

        @list = Algorithm.list
        if keyword
          keyword = keyword.downcase
          @list = @list.select do |data|
            data[:title]&.downcase&.include?(keyword) ||
              data[:description]&.downcase&.include?(keyword)
          end
        end
        case content_type
        when %r{application/json} || %r{application/ld+json}
          content_type :json
          halt @list.to_json
        else
          halt erb :_algo_list, layout: :algorithm_layout
        end
      end

      # Retrieves a specific algorithm’s metadata, supporting multiple formats.
      # @param algorithmid [String] The identifier of the algorithm.
      # @return [String] HTML, JSON, JSON-LD, or Turtle representation of the algorithm metadata.
      # @raise [Sinatra::NotFound] If the algorithm ID is not found.
      # @note Explicitly sets content type to 'text/turtle' as a workaround for clients requesting JSON but requiring Turtle.
      # @example
      #   # GET /champion/algorithms/u/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
      get '/champion/algorithms/*', provides: ['text/turtle', :html, 'application/ld+json', :json] do
        algorithmid = params[:splat].first
        algorithm = fetch_algorithm(algorithmid)
        @dcat = algorithm.gather_metadata # @dcat is an rdf::graph object

        warn 'content type', content_type
        # content_type = 'text/turtle'
        case content_type
        when %r{text/html}
          halt erb :algorithm_display, layout: :algorithm_layout
        when %r{application/json} || %r{application/ld+json}
          halt @dcat.dump(:jsonld)
        when %r{text/turtle}
          halt @dcat.dump(:turtle, writer: RDF::Turtle::Writer)
        end
        halt @dcat.dump(:turtle, writer: RDF::Turtle::Writer)
      end

      # Renders a form for initiating an algorithm assessment.
      # @return [String] The rendered ERB template for algorithm assessment initiation.
      # @example
      #   # GET /champion/assess/algorithms/new
      get '/champion/assess/algorithms/new' do
        @list = Algorithm.list
        halt erb :algorithm_initiate, layout: :algorithm_initiate_layout
      end

      # Redirects a POST request to assess an algorithm to the specific algorithm assessment endpoint.
      # @param calculation_uri [String] The Google Spreadsheet URI for the algorithm.
      # @return [void] Redirects to the algorithm assessment endpoint.
      # @raise [RuntimeError] If no calculation URI is provided.
      # @example
      #   # POST /champion/assess/algorithm
      #   # Form data: calculation_uri=https://docs.google.com/spreadsheets/d/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
      post '/champion/assess/algorithm' do
        if request.content_type == 'application/json'
          begin
            body = request.body.read # to see it!
            body = JSON.parse(body)
            if body.is_a?(Hash) && body['calculation_uri']
              algoid = body['calculation_uri']
            else
              error 406, 'invalid content'
            end
          rescue JSON::ParserError => e
            render_error(400, "Invalid JSON body before rewrite #{body}: #{e.message}")
          end
        elsif params['calculation_uri']
          algoid = params['calculation_uri']
        else
          error 406, 'Invalid content'
        end
        algoid = algoid.match(%r{/(\w/[^/]+)})[1] # e.g. /d/asfjkh2w31qo7yhesfdaiufhqliwuhe
        new_env = request.env.merge('PATH_INFO' => "/champion/assess/algorithm/#{algoid}")
        call(new_env)
      end

      # Returns the OpenAPI specification for an algorithm assessment endpoint.
      # @param algorithmid [String] The identifier of the algorithm.
      # @return [String] The OpenAPI specification in JSON format.
      # @example
      #   # GET /champion/assess/algorithm/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w

      get '/champion/assess/algorithm/*', provides: [:json] do
        algorithmid = params[:splat].first
        content_type :json
        openapi_spec = Algorithm.generate_assess_algorithm_openapi(algorithmid: algorithmid, base_url: champion_base_url)
        halt openapi_spec.to_json
      end

      # Redirects trailing slash requests for algorithm assessment to the canonical endpoint.
      # @param algorithmid [String] The identifier of the algorithm.
      # @return [void] Redirects to '/champion/assess/algorithm/:algorithmid' with a 301 status.
      # @example
      #   # GET /champion/assess/algorithm/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w/
      get '/champion/assess/algorithm/*/' do
        algorithmid = params[:splat].first
        redirect "/champion/assess/algorithm/#{algorithmid}", 301
      end

      # Executes an algorithm assessment with provided GUID or result set.
      # @param algorithmid [String] The identifier of the algorithm.
      # @return [String] HTML or JSON representation of the assessment results.
      # @raise [Sinatra::NotFound] If the algorithm ID is not found.
      # @raise [Sinatra::BadRequest] If neither GUID nor result set is provided, or if JSON is invalid.
      # @example
      #   # POST /champion/assess/algorithm/16s2klErdtZck2b6i2Zp_PjrgpBBnnrBKaAvTwrnMB4w
      #   # Body: {"guid": "https://example.org/target/456"}

      post '/champion/assess/algorithm/*', provides: %i[html json] do # no longer provides , 'application/ld+json'
        algorithmid = params[:splat].first

        scoringfunction = Algorithm.retrieve_by_id(algorithm_id: algorithmid)
        unless scoringfunction
          render_error(404,
                       'Need valid algorithm id (in the URL, and already registered in the FDP Index) is required')
        end
        warn "scoringfunction #{scoringfunction}"
        guid = nil
        resultset = nil
        request.body.rewind # resets the IO cursor to the beginning because it might be a path rewrite and already read
        if request.content_type == 'application/json'
          begin
            raw = request.body.read
            body = JSON.parse(raw)
            if body.is_a?(Hash) && (body.key?('guid') || body.key?('resultset'))
              # {"guid": ...} and/or {"resultset": ...}; either may be absent
              guid = blank_to_nil(body['guid'])
              resultset = body['resultset']
              resultset = resultset.to_json if resultset.is_a?(Hash) || resultset.is_a?(Array) # sent as JSON, not a string
              resultset = nil if resultset.to_s.strip.empty?
            else
              resultset = raw # the result set itself as the body (as the README documents)
            end
          rescue JSON::ParserError => e
            render_error(400, "Invalid JSON algo post #{raw}: #{e.message}")
          end
        else
          guid = blank_to_nil(params[:guid])
          # an empty form field must not hide an uploaded file (`||=` below)
          resultset = params[:resultset].to_s.strip.empty? ? nil : params[:resultset]
          if params[:file] && !params[:file].empty? && params[:file][:tempfile]
            begin
              resultset ||= params[:file][:tempfile].read
              JSON.parse(resultset)
            rescue JSON::ParserError => e
              render_error(400, "Invalid JSON file upload in uploaded file: #{e.message}")
            end
          end
        end

        render_error(400, 'GUID or ResultSet (or file upload) are required') unless resultset || guid

        algorithm = Algorithm.new(calculation_uri: scoringfunction, guid: guid, resultset: resultset,
                                  baseURI: champion_base_url)
        unless algorithm.valid
          render_error(406,
                       'The data provided were invalid. Check that you are using a registered algorithm')
        end
        @result = algorithm.process
        # @result is:    {
        #   metadata: metadata,
        #   test_results: test_results,
        #   narratives: narratives,
        #   resultset: resultset,
        #   testedguid: testedguid,
        #   guidances: guidances,
        #   tests: tests,
        #   conditions: conditions
        # }
        # warn "RESULT @result is #{@result.inspect} "
        # A TestResultSet containing one or more error TestResults is incomplete;
        # 207 lets clients detect that without inspecting the body.
        status 207 if @result[:has_errors]
        case content_type
        when %r{text/html}
          halt erb :algorithm_execution_output, layout: :algorithm_execution_layout
        when %r{application/json} || %r{application/ld+json}
          halt @result.to_json
          # when %r{text/turtle}
          #   # need to decide what to do with this...
          #   halt @result[:resultset]
        end
        halt 406
      end
    end

    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######
    ####    HELPERS   ######

    # Helper method to fetch and validate an algorithm by ID.
    # @param algorithm_id [String] The identifier of the algorithm.
    # @return [Algorithm] The initialized Algorithm instance.
    # @raise [Sinatra::NotFound] If the algorithm ID is not found.
    def fetch_algorithm(algorithm_id)
      calculation_uri = Algorithm.retrieve_by_id(algorithm_id: algorithm_id)
      if calculation_uri == false
        halt 406,
             erb(:error,
                 locals: { message: 'The server was unable to find that algorithm. This may be a temporary problem' })
      end
      Algorithm.new(calculation_uri: calculation_uri, guid: 'http://example.org/mock', baseURI: champion_base_url)
    end

    # A stripped string, or nil when absent or blank (so "" means "not given").
    def blank_to_nil(value)
      text = value.to_s.strip
      text.empty? ? nil : text
    end

    # HTTP status for a registration outcome: 200 accepted (with or without
    # warnings), 422 rejected by the FDP Index, 202 not yet confirmed.
    def registration_status(result)
      { rejected: 422, unconfirmed: 202 }.fetch(result.outcome, 200)
    end

    # Public base URL of this Champion (the equivalent of <host>/champion):
    # CHAMPION_BASE_URL when set, otherwise the address this request arrived on.
    # Used for algorithm identifiers and the example commands on pages.
    # @return [String] without a trailing slash
    def champion_base_url
      Configuration.champion_base_url || "#{request.base_url}/champion"
    end

    # Helper method to render error responses with a consistent template.
    # @param status [Integer] The HTTP status code (e.g., 400, 404).
    # @param message [String] The error message to display.
    # @return [String] The rendered ERB error template.
    def render_error(status, message)
      halt status, erb(:error, locals: { message: message })
    end
  end
end
