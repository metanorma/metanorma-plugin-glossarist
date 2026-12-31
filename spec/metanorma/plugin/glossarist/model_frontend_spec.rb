# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "metanorma"

MODEL_FRONTEND_AVAILABLE = begin
  require "metanorma/document"
  Metanorma::Document::Builder::Source
  true
rescue NameError, LoadError
  false
end

FRONTEND_FIXTURE_EXPECTATIONS = {
      "render" => {
        xml: ["<title>entity</title>", "concrete or abstract thing that exists"],
        html: ["concrete or abstract thing that exists"],
      },
      "import" => {
        xml: ["<title>biological entity</title>", "<title>material entity</title>",
              "<title>person</title>"],
        html: ["biological entity", "material entity", "person"],
      },
      "import_sections" => {
        xml: ["<title>Terms related to testing</title>",
              "<title>parent concept</title>"],
        html: ["Terms related to testing", "parent concept"],
      },
      "block" => {
        xml: ["<title>entity</title>", "<title>material entity</title>",
              "concrete or abstract thing that exists"],
        html: ["concrete or abstract thing that exists", "material entity"],
      },
      "block_template" => {
        xml: ["<title>entity</title>", "<title>material entity</title>",
              "concrete or abstract thing that exists"],
        html: ["concrete or abstract thing that exists", "material entity"],
      },
      "bibliography" => {
        xml: ["anchor=\"ISO_11179-1\"", "anchor=\"ISO_TS_14812_2022\"",
              "anchor=\"ISO_TS_14812_2023\""],
        html: ["ISO_11179-1", "ISO_TS_14812_2022", "ISO_TS_14812_2023"],
      },
      "bibliography_entry" => {
        xml: ["anchor=\"ISO_11179-1\"", "anchor=\"ISO_TS_14812_2022\""],
        html: ["ISO_11179-1", "ISO_TS_14812_2022"],
        html_absent: ["ISO_TS_14812_2023"],
      },
      "non_verbal" => {
        xml: ["Mixed reflection", "figures/mixed-reflection.svg",
              "unit-conversion", "SI base units", "metre", "wave-equation",
              "MathML"],
        html: ["Mixed reflection", "SI base units", "metre"],
      },
  "concept_refs" => {
    xml: ["<title>parent concept</title>", "figures/mixed-reflection.svg",
          "unit-conversion", "wave-equation"],
    html: ["parent concept", "Mixed reflection", "SI base units"],
  },
}.freeze

RSpec.describe "Glossarist model front end" do
  let(:fixtures_dir) { File.expand_path("../../../fixtures", __dir__) }
  let(:frontend_dir) { File.join(fixtures_dir, "model_frontend") }

  def build_xml(path, source: File.read(path), base_dir: File.dirname(path))
    core = Metanorma::Document::Builder::Source.parse(
      source, format: :asciidoc, base_dir: base_dir,
              resolve_includes: true, docfile: path
    )
    node = Metanorma::Document::Builder::Attributes.from_document(
      core, filename: path, backend: :standoc,
    )
    root = Metanorma::Document::Builder.build(
      core,
      root_class: Metanorma::Document::Builder.root_class_for(:standoc),
      node: node,
    )
    root.to_xml(declaration: true, encoding: "UTF-8",
                escape_entities: true)
  end

  before do
    skip "metanorma model front end not available" unless
      MODEL_FRONTEND_AVAILABLE
  end

  describe "Builder::Source.parse + Builder" do
    FRONTEND_FIXTURE_EXPECTATIONS.each do |name, expectations|
      it "builds the #{name} fixture document" do
        path = File.join(frontend_dir, "#{name}.adoc")
        xml = build_xml(path)

        expectations[:xml].each do |marker|
          expect(xml).to include(marker)
        end
      end
    end

    it "preprocesses directives in included files under the shared context" do
      Dir.mktmpdir("glossarist-include") do |dir|
        dataset = File.join(fixtures_dir, "dataset-glossarist-v2")
        main = File.join(dir, "main.adoc")
        File.write(File.join(dir, "part.adoc"), <<~ADOC)
          == Included Terms
          glossarist::render[ds, entity]
        ADOC
        source = <<~ADOC
          = Includes
          :docnumber: 10
          :copyright-year: 2026
          :copyright-holder: Test
          :glossarist-dataset: ds:#{dataset}

          == Main
          include::part.adoc[]
        ADOC
        File.write(main, source)

        xml = build_xml(main, source: source, base_dir: dir)

        expect(xml).to include("<title>entity</title>")
        expect(xml).to include("concrete or abstract thing that exists")
      end
    end
  end

  describe "Metanorma::Compile with frontend: :model" do
    FRONTEND_FIXTURE_EXPECTATIONS.each do |name, expectations|
      it "compiles the #{name} fixture document to HTML" do
        path = File.join(frontend_dir, "#{name}.adoc")
        Dir.mktmpdir("glossarist-compile") do |outdir|
          compile = Metanorma::Compile.new
          compile.compile(
            path, type: :standoc, frontend: :model,
                  extension_keys: [:html], agree_to_terms: true,
                  install_fonts: false, output_dir: outdir, novalid: true
          )

          expect(compile.errors).to be_empty
          html_path = File.join(outdir, "#{name}.html")
          expect(File).to exist(html_path)
          html = File.read(html_path)
          expectations[:html].each do |marker|
            expect(html).to include(marker)
          end
          Array(expectations[:html_absent]).each do |marker|
            expect(html).not_to include(marker)
          end
        end
      end
    end
  end
end
