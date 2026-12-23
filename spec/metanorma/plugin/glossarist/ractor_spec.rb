# frozen_string_literal: true

require "spec_helper"

# Reports a worker Ractor's outcome to its port: [:ok, value] or
# [:error, class, message].
module RactorSpecHelper
  def self.report(port)
    port.send([:ok, yield])
  rescue Exception => e # rubocop:disable Lint/RescueException
    port.send([:error, e.class.name, e.message])
  end
end

# Conformance examples for non-main Ractors (metanorma compiles documents
# in Ractor workers): the plugin's caches live in Ractor-local storage and
# are reachable from a worker. Parsing a Liquid template in a worker is
# left to Liquid's own Ractor support, so these examples pin the plugin's
# storage only.
RSpec.describe Metanorma::Plugin::Glossarist, "Ractor conformance" do
  next unless defined?(Ractor) &&
    Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.0")

  def worker_result(port)
    result = port.receive
    unless result.first == :ok
      raise "worker failed: #{result[1]}: #{result[2]}"
    end

    result[1]
  end

  it "builds the resolver caches inside a non-main Ractor" do
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        resolver = Metanorma::Plugin::Glossarist::ConceptPathResolver
        parts = resolver.parsed_parts("term.localizations[0].name")
        [parts, resolver.resolve_cache]
      end
    end
    parts, cache = worker_result(port)
    expect(parts).to eq(%w[term localizations] + [0, "name"])
    expect(cache).to eq({})
  end

  it "keeps the shared dataset store and its lock per Ractor" do
    Metanorma::Plugin::Glossarist::DatasetRegistry.clear_shared_stores
    port = Ractor::Port.new
    Ractor.new(port) do |p|
      RactorSpecHelper.report(p) do
        registry = Metanorma::Plugin::Glossarist::DatasetRegistry
        locked = registry.shared_stores_mutex.synchronize { :locked }
        registry.clear_shared_stores
        [locked, Ractor.current[:glossarist_shared_stores]]
      end
    end
    expect(worker_result(port)).to eq([:locked, nil])
    expect(Metanorma::Plugin::Glossarist::DatasetRegistry.shared_stores_mutex)
      .to be_a(Mutex)
  end
end
