# frozen_string_literal: true

require "spec_helper"
require "open3"
require "rbconfig"

# Ractor contract for the plugin's Liquid surface: metanorma compiles documents
# in non-main Ractors, and there Liquid's process-global registration is closed.
# A worker is handed a bare Liquid::Environment.default holding only Liquid's
# own tags and filters, so the plugin's tag is unknown in a worker and its
# filters silently no-op (Liquid::Strainer#invoke returns its argument in lax
# mode) unless the plugin composes its own environment.
#
# Every example runs in a child Ruby process: the host-side seal the plugin's
# API needs (spec/support/ractor_host_seal.rb, the same seal metanorma installs
# before workers spawn) belongs to a main Ractor, and once a process has
# spawned a Ractor the rest of this suite would run under it.
RSpec.describe Metanorma::Plugin::Glossarist::Liquid::PluginEnvironment do
  # The host-side seal the child processes install in their main Ractor.
  def seal_path
    File.expand_path("../../../../support/ractor_host_seal", __dir__)
  end

  # Runs the body inside Ractor.new in a fresh process and returns its printed
  # result. Ractor#take became Ractor#value in Ruby 4.0.
  def in_child_ractor(args, body)
    script = +"require \"metanorma-plugin-glossarist\"\n"
    script << "require #{seal_path.inspect}\n"
    script << "RactorHostSeal.install!\n"
    script << "ractor = Ractor.new(#{args.inspect}) { |*a| #{body} }\n"
    script << "print(RUBY_VERSION.start_with?('3.') ? " \
              "ractor.take : ractor.value)\n"

    out, err, status = Open3.capture3(RbConfig.ruby, "-Ilib", "-e", script)
    raise "#{err}#{out}" unless status.success?

    out
  end

  # Renders +source+ with the plugin's Liquid surface in the worker.
  def render_body(source, assigns = {})
    "Metanorma::Plugin::Glossarist::LiquidRendering.render(#{source.inspect}, " \
      "include_paths: [], patterns: ['%s.liquid'], assigns: #{assigns.inspect})"
  end

  # Parses +source+ with the plugin's Liquid surface in the worker.
  def parse_body(source)
    "::Liquid::Template.parse(#{source.inspect}, environment: " \
      "Metanorma::Plugin::Glossarist::Liquid::PluginEnvironment.current)"
  end

  it "runs the plugin's custom filters in a non-main Ractor" do
    # format_ref turns the separators into underscores, and values reads a
    # Hash: a worker whose environment lacks the filters returns each filter's
    # argument untouched instead (Liquid::Strainer#invoke in lax mode).
    source = '{{ ref | format_ref }}|{{ terms | values | join: "," }}'
    assigns = { "ref" => "a/b", "terms" => { "one" => 1, "two" => 2 } }

    result = in_child_ractor(nil, "#{render_body(source, assigns)}.inspect")

    expect(result).to eq('"a_b|1,2"')
  end

  it "sanitizes urn references in a non-main Ractor" do
    source = "{{ citation | sanitize_references }}"
    assigns = { "citation" => "{{urn:iso:std:foo,display}}" }

    result = in_child_ractor(nil, "#{render_body(source, assigns)}.inspect")

    expect(result).to eq('"{{urn_iso_std_foo,display}}"')
  end

  it "resolves the with_glossarist_context tag in a non-main Ractor" do
    source = "{% with_glossarist_context concepts=unused %}x{% endwith_glossarist_context %}"

    # Parsing, not rendering: a worker handed only the host's default
    # environment raises Liquid::SyntaxError: Unknown tag
    # 'with_glossarist_context' here. Rendering the tag further loads a
    # glossarist dataset, which is blocked in a worker by lutaml-model's own
    # class-level store state (Lutaml::Store::Adapter), outside this gem.
    body = "#{parse_body(source)}.root.nodelist.first.class.name"

    result = in_child_ractor(nil, body)

    expect(result).to eq(
      "Metanorma::Plugin::Glossarist::Liquid::WithGlossaristContext",
    )
  end

  it "runs the model-front-end source processor in a non-main Ractor" do
    result = in_child_ractor(
      nil,
      "document = Metanorma::Plugin::Glossarist::Model::Document" \
      ".new(attributes: { \"docfile\" => \"test.adoc\" }); " \
      "Metanorma::Plugin::Glossarist::Model::Source.new(document)" \
      ".process(\"== Scope\\nPlain text.\\n\").inspect",
    )

    expect(result).to include("Plain text.")
  end

  it "keeps the plugin's environment per Ractor" do
    result = in_child_ractor(
      nil,
      "env = Metanorma::Plugin::Glossarist::Liquid::PluginEnvironment.current;" \
      "[env.equal?(::Liquid::Environment.default), " \
      "env.tags.key?('with_glossarist_context')].inspect",
    )

    expect(result).to eq("[false, true]")
  end
end
