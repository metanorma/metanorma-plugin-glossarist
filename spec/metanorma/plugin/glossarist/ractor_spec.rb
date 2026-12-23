# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Glossarist plugin Ractor safety" do
  it "builds the resolver/template caches inside a non-main Ractor" do
    result = Ractor.new do
      Metanorma::Plugin::Glossarist::ConceptPathResolver.parsed_parts("a.b")
      Metanorma::Plugin::Glossarist::ConceptPathResolver.resolve_cache
      Metanorma::Plugin::Glossarist::LiquidRendering
        .cached_template("{{ x }}")
      true
    end.value

    expect(result).to be(true)
  end
end
