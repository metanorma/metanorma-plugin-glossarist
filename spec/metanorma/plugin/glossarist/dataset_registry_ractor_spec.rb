# frozen_string_literal: true

require "spec_helper"

# Conformance examples for non-main Ractors (metanorma compiles documents
# in Ractor workers): the shared dataset store and its lock live in
# Ractor-local storage and are reachable from a worker.
RSpec.describe Metanorma::Plugin::Glossarist::DatasetRegistry do
  next unless defined?(Ractor) &&
    Gem::Version.new(RUBY_VERSION) >= Gem::Version.new("4.0")

  def worker_result(port)
    result = port.receive
    unless result.first == :ok
      raise "worker failed: #{result[1]}: #{result[2]}"
    end

    result[1]
  end

  it "keeps the shared dataset store and its lock per Ractor" do
    described_class.clear_shared_stores
    port = Ractor::Port.new
    Ractor.new(port, described_class) do |p, registry|
      RactorSpecHelper.report(p) do
        locked = registry.shared_stores_mutex.synchronize { :locked }
        registry.clear_shared_stores
        [locked, Ractor.current[:glossarist_shared_stores]]
      end
    end
    expect(worker_result(port)).to eq([:locked, nil])
    expect(described_class.shared_stores_mutex).to be_a(Mutex)
  end
end
