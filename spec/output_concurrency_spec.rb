# spec/output_concurrency_spec.rb
require 'spec_helper'

# Champion serves requests on several threads, so assessments can finish at
# the same moment. Building their result sets used SPARQL.parse/execute, which
# is not thread-safe: with 8 at once, most rounds failed ("'Prologue' operator
# not implemented", corrupted solutions).
RSpec.describe Champion::Output do
  it 'builds result sets safely when several assessments finish at once' do
    results = [{ '@graph' => [] }] * 3
    errors = []
    5.times do
      threads = Array.new(8) do
        Thread.new do
          described_class.new(benchmarkid: 'b', subject: 'https://example.org/x').build_output(results: results)
          nil
        rescue StandardError, NotImplementedError => e
          e
        end
      end
      errors.concat(threads.map(&:value).compact)
    end
    expect(errors.map { |e| "#{e.class}: #{e.message}" }).to be_empty
  end
end
