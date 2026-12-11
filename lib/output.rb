module Champion
  class Output
    require 'cgi'
    require 'securerandom'
    require 'rdf/vocab'

    include RDF
    extend Forwardable

    def_delegators Champion::Output, :triplify
    OUTPUT_VERSION = '1.5.0'.freeze

    FTR_CONTEXT = {
      '@context': {
        dcat: 'http://www.w3.org/ns/dcat#',
        dcterms: 'http://purl.org/dc/terms/',
        rdfs: 'http://www.w3.org/2000/01/rdf-schema#',
        owl: 'http://www.w3.org/2002/07/owl#',
        prov: 'http://www.w3.org/ns/prov#',
        ftr: 'https://w3id.org/ftr#',
        dqv: 'http://www.w3.org/ns/dqv#',
        vivo: 'http://vivoweb.org/ontology/core#',
        dpv: 'https://w3id.org/dpv#',
        doap: 'http://usefulinc.com/ns/doap#',

        assessmentTarget: { '@id': 'ftr:assessmentTarget' },
        contactPoint: { '@id': 'dcat:contactPoint' },
        endpointDescription: { '@id': 'dcat:endpointDescription' },
        endpointURL: { '@id': 'dcat:endpointURL' },
        hadMember: { '@id': 'prov:hadMember' },
        hasAssociatedMetric: { '@id': 'ftr:hasAssociatedMetric' },
        hasBenchmark: { '@id': 'ftr:hasBenchmark' },
        hasImplementation: { '@id': 'https://semanticscience.org/resource/SIO_000234' },
        inDimension: { '@id': 'dqv:inDimension' },
        invokesTest: { '@id': 'ftr:invokesTest' },
        isApplicableFor: { '@id': 'dpv:isApplicableFor' },
        isImplementationOf: { '@id': 'https://semanticscience.org/resource/SIO_000233' },
        landingPage: { '@id': 'dcat:landingPage' },
        license: { '@id': 'dcterms:license' },
        outputFromAlgorithm: { '@id': 'ftr:outputFromAlgorithm' },
        outputFromTest: { '@id': 'ftr:outputFromTest' },
        repository: { '@id': 'doap:repository' },
        scoredTestResults: { '@id': 'ftr:scoredTestResults' },
        scoringFunction: { '@id': 'ftr:scoringFunction' },
        theme: { '@id': 'dcat:theme' },
        used: { '@id': 'prov:used' },
        wasAssociatedWith: { '@id': 'prov:wasAssociatedWith' },
        wasAttributedTo: { '@id': 'prov:wasAttributedTo' },
        wasDerivedFrom: { '@id': 'prov:wasDerivedFrom' },
        wasGeneratedBy: { '@id': 'prov:wasGeneratedBy' },
        wasStartedBy: { '@id': 'prov:wasStartedBy' },

        abbreviation: { '@id': 'vivo:abbreviation' },
        affectedElements: { '@id': 'ftr:affectedElements' },
        applicationArea: { '@id': 'ftr:applicationArea' },
        completion: { '@id': 'ftr:completion' },
        description: { '@id': 'dcterms:description' },
        hasNegativeValidation: { '@id': 'ftr:hasNegativeValidation' },
        hasPositiveValidation: { '@id': 'ftr:hasPositiveValidation' },
        identifier: { '@id': 'dcterms:identifier' },
        keyword: { '@id': 'dcat:keyword' },
        log: { '@id': 'ftr:log' },
        generatedAtTime: { '@id': 'prov:generatedAtTime' },
        status: { '@id': 'ftr:status' },
        supportedBy: { '@id': 'ftr:supportedBy' },
        title: { '@id': 'dcterms:title' },
        value: { '@id': 'prov:value' },
        version: { '@id': 'dcat:version' },

        Activity: { '@id': 'prov:Activity', '@type': '@id' },
        Agent: { '@id': 'prov:Agent', '@type': '@id' },
        Benchmark: { '@id': 'ftr:Benchmark', '@type': '@id' },
        BenchmarkScore: { '@id': 'ftr:BenchmarkScore', '@type': '@id' },
        Collection: { '@id': 'prov:Collection', '@type': '@id' },
        DataService: { '@id': 'dcat:DataService', '@type': '@id' },
        Dimension: { '@id': 'dqv:Dimension', '@type': '@id' },
        Entity: { '@id': 'prov:Entity', '@type': '@id' },
        Metric: { '@id': 'ftr:Metric', '@type': '@id' },
        QualityMeasurement: { '@id': 'dqv:QualityMeasurement', '@type': '@id' },
        ScoringAlgorithm: { '@id': 'ftr:ScoringAlgorithm', '@type': '@id' },
        Test: { '@id': 'ftr:Test', '@type': '@id' },
        TestExecutionActivity: { '@id': 'ftr:TestExecutionActivity', '@type': '@id' },
        TestResult: { '@id': 'ftr:TestResult', '@type': '@id' },
        TestResultSet: { '@id': 'ftr:TestResultSet', '@type': '@id' }
      }
    }.freeze

    attr_accessor :subject, :benchmarkid, :description, :version, :license, :score, :title, :uniqueid

    def initialize(subject:, benchmarkid:, description: 'Results of the execution of a Benchmark', title: 'FAIR Champion output', version: '0.0.1', summary: 'Results of the execution of a Benchmark',
                   license: 'https://creativecommons.org/licenses/by/4.0/', score: '')
      @score = score
      @subject = subject # the thing that was tested
      @benchmarkid = benchmarkid
      @uniqueid = "urn:fairchampionoutput:#{SecureRandom.uuid}"
      @title = title
      @description = description
      @license = license
      @dt = Time.now.iso8601
      @version = version
      @summary = "#{summary} #{benchmarkid}"
    end

    def build_output(results:)
      g = RDF::Graph.new
      schema = RDF::Vocab::SCHEMA
      _xsd = RDF::Vocab::XSD
      dct = RDF::Vocab::DC
      prov = RDF::Vocab::PROV
      _dcat = RDF::Vocab::DCAT
      _dqv = RDF::Vocabulary.new('http://www.w3.org/ns/dqv#')

      ftr = RDF::Vocabulary.new('https://w3id.org/ftr#')
      sio = RDF::Vocabulary.new('http://semanticscience.org/resource/')

      time = Time.now.iso8601

      triplify(uniqueid, RDF.type, ftr.TestResultSet, g)
      triplify(uniqueid, RDF.type, RDF::Vocab::PROV.Collection, g)
      triplify(uniqueid, dct.identifier, uniqueid, g)
      triplify(uniqueid, dct.title, title, g)
      triplify(uniqueid, dct.description, description, g)
      triplify(uniqueid, dct.license, license, g)

      # authorid = 'urn:fairchampionauthor:' + SecureRandom.uuid
      # triplify(uniqueid, RDF::Vocab::PROV.wasAttributedTo, authorid, g)
      # triplify(uniqueid, schema.author, authorid, g)
      # triplify(authorid, RDF.type, RDF::Vocab::PROV.Agent, g)
      # contactid = 'urn:fairchampioncontact:' + SecureRandom.uuid
      # triplify(authorid, schema.contactPoint, contactid, g)
      # triplify(contactid, schema.url, 'https://wilkinsonlab.info', g)
      # triplify(contactid, RDF.type, schema.ContactPoint, g)

      testedguidnode = 'urn:ostrails:testedidentifiernode:resultset:' + SecureRandom.uuid
      softwarenode = 'urn:ostrails:softwareidentifiernode:' + SecureRandom.uuid

      triplify(testedguidnode, RDF.type, prov.Entity, g)
      triplify(testedguidnode, dct.identifier, subject, g, datatype: 'xsd:string')

      triplify(uniqueid, ftr.assessmentTarget, testedguidnode, g)

      championexecution = "urn:fairchampionexecution:#{SecureRandom.uuid}"
      triplify(uniqueid, RDF::Vocab::PROV.wasGeneratedBy, championexecution, g)
      triplify(uniqueid, RDF::Vocab::PROV.generatedAtTime, time, g)
      triplify(championexecution, RDF.type, ftr.TestExecutionActivity, g)
      triplify(championexecution, prov.used, testedguidnode, g)
      triplify(championexecution, schema.softwareVersion, OUTPUT_VERSION, g)
      triplify(championexecution, prov.wasAssociatedWith, softwarenode, g)

      triplify(softwarenode, RDF.type, prov.SoftwareAgent, g)
      triplify(softwarenode, RDF.type, prov.Agent, g)
      triplify(softwarenode, dct.identifier, 'https://w3id.org/FAIR-Champion', g, datatype: 'xsd:string')
      triplify(softwarenode, RDFS.label, 'FAIR Champion', g)

      # here is where we add the individual test outputs to the main graph (g),
      # and the "hadMember" property
      add_members(uniqueid: uniqueid, testoutputs: results, graph: g)

      # deprecated after release 1.0.0
      # tid = "urn:fairtestsetsubject:" + SecureRandom.uuid
      # triplify(uniqueid, RDF::Vocab::PROV.wasDerivedFrom, tid, g)
      # triplify(tid, RDF.type, RDF::Vocab::PROV.Entity, g)
      # triplify(tid, schema.identifier, subject, g)
      # triplify(tid, schema.url, subject, g) if subject =~ /^https?\:\/\//

      # g.dump(:jsonld)
      w = RDF::Writer.for(:jsonld)
      w.dump(g, nil, prefixes: {
               xsd: RDF::Vocab::XSD,
               prov: RDF::Vocab::PROV,
               dct: RDF::Vocab::DC,
               dcat: RDF::Vocab::DCAT,
               ftr: ftr,
               sio: sio,
               schema: schema
             })
    end

    def add_members(uniqueid:, testoutputs:, graph:)
      # graph is the TestResultSet graph
      # # testoutputs are the JSON parsed documents that are the output of the individual tests, which we need to add to the graph and link with hadMember
      testoutputs.each do |test|
        # need to munge the test because RDF::Reader doesnt like
        # having a context that needs to be resovled
        local_context = FTR_CONTEXT['@context'] # Replace the URL with the hash

        g = RDF::Graph.new
        safe_json = test.to_json.encode('UTF-8', invalid: :replace, undef: :replace, replace: "\u{FFFD}")
        data = StringIO.new(safe_json)
        begin
          RDF::Reader.for(:jsonld).new(data, expandContext: local_context) do |reader|
            reader.each_statement do |statement|
              g << statement # this is only to query for the root id
              graph << statement # this is the entire output graph
            end
          end
        rescue StandardError => e
          warn "Error processing test output: #{e.message}"
          add_error_stub(uniqueid: uniqueid, message: "JSON-LD parse failed: #{e.message}", test: test, graph: graph)
          next
        end

        # The ftr:TestResult node(s) of this output. A plain graph pattern, not
        # SPARQL.parse/execute: the SPARQL parser is not thread-safe, and
        # simultaneous assessments (one thread each) intermittently failed here
        # with "'Prologue' operator not implemented" and similar errors.
        result_node = g.query([nil, RDF.type, RDF::URI('https://w3id.org/ftr#TestResult')]).map(&:subject).uniq.first
        unless result_node
          warn 'No ftr:TestResult node found in test output'
          add_error_stub(uniqueid: uniqueid, message: 'Test service returned a response with no ftr:TestResult node',
                         test: test, graph: graph)
          next
        end

        testid = result_node.to_s
        triplify(uniqueid, RDF::Vocab::PROV.hadMember, testid, graph)
      end
    end

    def add_error_stub(uniqueid:, message:, test:, graph:)
      ftr = RDF::Vocabulary.new('https://w3id.org/ftr#')
      stub_id = "urn:fairchampion:error:#{SecureRandom.uuid}"
      triplify(stub_id, RDF.type, ftr.TestResult, graph)
      triplify(stub_id, ftr.status, 'indeterminate', graph)
      triplify(stub_id, ftr.log, "#{message} | content: #{test.to_json[0..300]}", graph)
      triplify(uniqueid, RDF::Vocab::PROV.hadMember, stub_id, graph)
    end

    def self.triplify(s, p, o, repo, datatype: nil, context: nil)
      # warn "context #{context}"
      s = s.strip if s.instance_of?(String)
      p = p.strip if p.instance_of?(String)
      o = o.strip if o.instance_of?(String)
      return false if s.to_s.empty? || p.to_s.empty? || o.to_s.empty? || repo.to_s.empty?

      unless s.respond_to?('uri')

        if s.to_s =~ %r{^\w+:/?/?[^\s]+}
          s = RDF::URI.new(s.to_s)
        else
          abort "Subject #{s} must be a URI-compatible thingy"
        end
      end

      unless p.respond_to?('uri')

        if p.to_s =~ %r{^\w+:/?/?[^\s]+}
          p = RDF::URI.new(p.to_s)
        else
          abort "Predicate #{p} must be a URI-compatible thingy"
        end
      end

      unless o.respond_to?('uri?')
        o = if datatype
              RDF::Literal.new(o.to_s, datatype: datatype)
            elsif o.to_s =~ %r{\A\w+:/?/?\w[^\s]+}
              RDF::URI.new(o.to_s)
            elsif o.to_s =~ /^\d{4}-[01]\d-[0-3]\dT[0-2]\d:[0-5]\d/
              RDF::Literal.new(o.to_s, datatype: RDF::XSD.date)
            elsif o.to_s =~ /^[+-]?\d+\.\d+/ && o.to_s !~ /[^+\-\d.]/ # has to only be digits
              RDF::Literal.new(o.to_s, datatype: RDF::XSD.float)
            elsif o.to_s =~ /^[+-]?[0-9]+$/ && o.to_s !~ /[^+\-\d.]/ # has to only be digits
              RDF::Literal.new(o.to_s, datatype: RDF::XSD.int)
            else
              RDF::Literal.new(o.to_s, language: :en)
            end
      end
      if context
        unless context.respond_to?('uri')
          if context.to_s =~ %r{^\w+:/?/?[^\s]+}
            context = RDF::URI.new(context.to_s)
          else
            abort "Context #{context} must be a URI-compatible thingy"
          end
        end
        # warn "adding quad with context #{context}"
        triple = RDF::Statement(s, p, o, graph_name: context)
        # warn triple.to_quad, "\n"
      else
        # warn "adding TRIPLE"
        triple = RDF::Statement(s, p, o)
      end
      repo.insert(triple)
      true
    end
  end
end
