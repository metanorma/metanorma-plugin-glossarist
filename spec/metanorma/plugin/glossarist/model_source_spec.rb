# frozen_string_literal: true

RSpec.describe "Glossarist model front-end source preprocessing" do
  let(:fixtures_dir) do
    File.expand_path("../../../fixtures", __dir__)
  end

  let(:frontend_dir) { File.join(fixtures_dir, "model_frontend") }

  let(:document) do
    Metanorma::Plugin::Glossarist::Model::Document.new(
      attributes: { "docfile" => File.join(frontend_dir, "document.adoc") },
    )
  end

  let(:source) { Metanorma::Plugin::Glossarist::Model::Source.new(document) }

  def fixture_source(name)
    path = File.join(frontend_dir, "#{name}.adoc")
    doc = Metanorma::Plugin::Glossarist::Model::Document.new(
      attributes: { "docfile" => path },
    )
    processor = Metanorma::Plugin::Glossarist::Model::Source.new(doc)
    processor.process(File.read(path))
  end

  def process(text)
    source.process(text)
  end

  describe Metanorma::Plugin::Glossarist::Model::Document do
    it "resolves a relative path against the given base directory" do
      Dir.mktmpdir do |base|
        doc = described_class.new(
          attributes: { "docfile" => File.join(base, "document.adoc") },
        )
        expect(doc.path_resolver.system_path("dataset", base))
          .to eq(File.join(base, "dataset"))
        absolute = File.join(base, "abs", "dataset")
        expect(doc.path_resolver.system_path(absolute, base))
          .to eq(absolute)
      end
    end

    it "reads attributes by name" do
      doc = described_class.new(
        attributes: { "docfile" => File.join(Dir.tmpdir, "doc.adoc") },
      )
      expect(doc.attr("docfile")).to eq(File.join(Dir.tmpdir, "doc.adoc"))
    end
  end

  describe "directives" do
    it "expands :glossarist-dataset: and glossarist::render" do
      out = fixture_source("render")
      expect(out).to include("[[3.1.1.1]]")
      expect(out).to include("=== entity")
      expect(out).to include("concrete or abstract thing that exists")
      expect(out).not_to include(":glossarist-dataset:")
    end

    it "expands glossarist::import" do
      out = fixture_source("import")
      expect(out).to include("=== biological entity")
      expect(out).to include("=== entity")
      expect(out).to include("=== material entity")
      expect(out).to include("=== person")
    end

    it "applies import anchor-prefix and sort options" do
      out = process(<<~ADOC)
        :glossarist-dataset: ds:#{File.join(fixtures_dir,
                                            "dataset-glossarist-v2")}

        == Terms
        glossarist::import[ds, anchor-prefix=prefix-, sort_by=term]
      ADOC
      expect(out).to include("[[prefix-3.1.1.5]]")
      expect(out.index("biological entity"))
        .to be < out.index("=== entity")
    end

    it "expands glossarist::import_sections" do
      out = fixture_source("import_sections")
      expect(out).to include("=== Terms related to testing")
      expect(out).to include("parent concept")
      expect(out).not_to include("standalone concept")
    end

    it "applies section_exclude on glossarist::import_sections" do
      out = process(<<~ADOC)
        :glossarist-dataset: ds:#{File.join(fixtures_dir,
                                            "dataset-glossarist-v3")}

        == Terms
        glossarist::import_sections[ds, section_exclude=3]
      ADOC
      expect(out).not_to include("Terms related to testing")
    end

    it "expands a glossarist block with filters" do
      out = fixture_source("block")
      expect(out).to include("==== entity")
      expect(out).to include("==== material entity")
      expect(out).to include("concrete or abstract thing that exists")
      expect(out).not_to include("[glossarist,")
    end

    it "expands a glossarist block with an inline path and template folder" do
      out = fixture_source("block_template")
      expect(out).to include("==== entity")
      expect(out).to include("==== material entity")
      expect(out).to include("concrete or abstract thing that exists")
    end

    it "expands glossarist::render_bibliography" do
      out = fixture_source("bibliography")
      expect(out).to include("* [[[ISO_11179-1,ISO 11179-1]]]")
      expect(out).to include("* [[[ISO_TS_14812_2022,ISO/TS 14812:2022]]]")
      expect(out).to include("* [[[ISO_TS_14812_2023,ISO/TS 14812:2023]]]")
    end

    it "expands glossarist::render_bibliography_entry" do
      out = fixture_source("bibliography_entry")
      expect(out).to include("* [[[ISO_11179-1,ISO 11179-1]]]")
      expect(out).to include("* [[[ISO_TS_14812_2022,ISO/TS 14812:2022]]]")
      expect(out).not_to include("ISO_TS_14812_2023")
    end

    it "expands glossarist::render_figures, tables and formulas" do
      out = fixture_source("non_verbal")
      expect(out).to include("[[mixed-reflection]]")
      expect(out).to include(".Mixed reflection")
      expect(out).to include("image::figures/mixed-reflection.svg")
      expect(out).to include("[[unit-conversion]]")
      expect(out).to include(".SI base units")
      expect(out).to include("|===")
      expect(out).to include("|metre |m |L")
      expect(out).to include("[[wave-equation]]")
      expect(out).to include(".Electromagnetic wave equation")
      expect(out).to include("[stem]")
      expect(out).to include("++++")
    end

    it "renders concept-attached non-verbal refs" do
      out = fixture_source("concept_refs")
      expect(out).to include("parent concept")
      expect(out).to include("[[mixed-reflection]]")
      expect(out).to include("[[unit-conversion]]")
      expect(out).to include("[[wave-equation]]")
    end

    it "registers multiple datasets in one :glossarist-dataset: line" do
      v2 = File.join(fixtures_dir, "dataset-glossarist-v2")
      v3 = File.join(fixtures_dir, "dataset-glossarist-v3")
      out = process(<<~ADOC)
        :glossarist-dataset: a:#{v2};b:#{v3}

        glossarist::render[a, entity]
      ADOC
      expect(out).to include("=== entity")
    end

    it "handles an invalid dataset without raising" do
      invalid = File.join(fixtures_dir, "invalid_dataset")
      expect do
        process(<<~ADOC)
          [glossarist,#{invalid},concepts]
          ----
          {% for concept in concepts %}{{ concept.data.id }}{% endfor %}
          ----
        ADOC
      end.not_to raise_error
    end
  end

  describe "state across document and includes" do
    it "shares the registered dataset and heading depth between calls" do
      out = process(<<~ADOC)
        :glossarist-dataset: ds:../dataset-glossarist-v2

        === Section
      ADOC
      expect(out).not_to include(":glossarist-dataset:")

      rendered = process("glossarist::render[ds, entity]")
      expect(rendered).to include("==== entity")
    end

    it "resets state for a new source parse" do
      first = Metanorma::Plugin::Glossarist::Model::Source.new(document)
      first.process(":glossarist-dataset: ds:../dataset-glossarist-v2\n")
      second = Metanorma::Plugin::Glossarist::Model::Source.new(document)
      out = second.process("glossarist::render[ds, entity]")
      expect(out).not_to include("entity")
    end
  end

  describe "plain text" do
    it "returns text without directives unchanged" do
      input = "= Title\n\n== Scope\nPlain text.\n"
      expect(process(input)).to eq(input)
    end

    it "preserves input without a trailing newline" do
      expect(process("plain text")).to eq("plain text")
    end

    it "returns an empty string for empty input" do
      expect(process("")).to eq("")
    end
  end

  describe Metanorma::Plugin::Glossarist::ModelHook do
    it "registers the before_parse hook with Ceradoc" do
      hook_ids = Ceradoc::Hooks.list(:before_parse).map { |hook| hook[:id] }
      expect(hook_ids).to include(described_class::HOOK_NAME)
    end

    it "returns the text unchanged outside a model source parse" do
      input = "== Scope\nText.\n"
      expect(described_class.call(input, :asciidoc)).to eq(input)
    end

    it "ignores non-asciidoc formats" do
      input = ":glossarist-dataset: ds:../dataset-glossarist-v2\n"
      expect(described_class.call(input, :markdown)).to eq(input)
    end

    it "processes asciidoc text inside a model source parse context" do
      unless defined?(Metanorma::Document::Builder::Source)
        skip "metanorma model front end not available"
      end

      docfile = File.join(frontend_dir, "render.adoc")
      result = Metanorma::Document::Builder::Source.with_document_context(
        base_dir: frontend_dir, docfile: docfile,
      ) do
        described_class.call(File.read(docfile), :asciidoc)
      end
      expect(result).to include("=== entity")
      expect(result).to include("concrete or abstract thing that exists")
    end
  end

  describe "Asciidoctor isolation" do
    it "keeps Asciidoctor out of the model path files" do
      model_files = %w[
        model_hook.rb
        source_processor.rb
        model/document.rb
        model/source.rb
      ].map do |file|
        File.read(File.expand_path(
          "../../../../lib/metanorma/plugin/glossarist/#{file}", __dir__
        ))
      end

      model_files.each do |code|
        expect(code).not_to match(/require\s+["']asciidoctor/)
        expect(code).not_to include("Asciidoctor::")
      end
    end
  end
end
