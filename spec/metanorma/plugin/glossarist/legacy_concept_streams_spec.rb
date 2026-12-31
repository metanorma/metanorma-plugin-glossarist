# frozen_string_literal: true

RSpec.describe Metanorma::Plugin::Glossarist::LegacyConceptStreams do
  let(:legacy_path) do
    File.expand_path("../../../fixtures/dataset-legacy-concept-streams",
                     __dir__)
  end
  let(:split_v2_path) do
    File.expand_path("../../../fixtures/dataset-glossarist-v2", __dir__)
  end
  let(:v3_path) do
    File.expand_path("../../../fixtures/dataset-glossarist-v3", __dir__)
  end

  describe ".load" do
    it "assembles the main concept last stream with its localizations" do
      concepts = described_class.load(legacy_path)
      first = concepts.find { |c| c.data.id == "001" }

      expect(first.data.localized_concepts.keys).to contain_exactly("eng",
                                                                    "fra", "deu")
      expect(first.localization("fra").data.terms.first.designation)
        .to eq("absorption atmosphérique")
      expect(first.localization("eng").data.definition.first.content)
        .to eq("absorption of specific wavelengths of solar energy")
      expect(first.localization("deu").data.terms.first.designation)
        .to eq("atmosphärische Absorption")
    end

    it "reads a stream whose main concept already comes first" do
      second = described_class.load(legacy_path)
        .find { |c| c.data.id == "002" }

      expect(second.data.localized_concepts.keys).to contain_exactly("eng",
                                                                     "fra")
      expect(second.localization("eng").data.terms.first.designation)
        .to eq("advection")
    end

    it "returns nil for the layouts GlossaryStore reads itself" do
      expect(described_class.load(split_v2_path)).to be_nil
      expect(described_class.load(v3_path)).to be_nil
    end
  end

  describe ".ordered_stream" do
    let(:main_last) { File.read(File.join(legacy_path, "concept/001.yaml")) }
    let(:main_first) { File.read(File.join(legacy_path, "concept/002.yaml")) }

    it "moves a trailing main concept to the first document" do
      ordered = described_class.ordered_stream(main_last)
      documents = ordered.split(/^---\s*$/).reject do |document|
        document.strip.empty? || !document.include?("data:")
      end

      expect(documents.first).to include("identifier: '001'")
      expect(documents.last).to include("001-DEU")
    end

    it "leaves a main-first stream and a single document untouched" do
      expect(described_class.ordered_stream(main_first)).to eq(main_first)
      expect(described_class.ordered_stream("---\ndata: {}\n"))
        .to eq("---\ndata: {}\n")
    end
  end

  describe "through the dataset registry" do
    it "yields whole concepts to templates" do
      concepts = Metanorma::Plugin::Glossarist::DatasetRegistry.new
        .concepts_at(legacy_path)
      first = concepts.find { |c| c.data.id == "001" }

      expect(concepts.size).to eq(2)
      expect(first.data.localizations["fra"].data.terms[0].designation)
        .to eq("absorption atmosphérique")
      expect(first.data.localizations["deu"].data.terms[0].designation)
        .to eq("atmosphärische Absorption")
    end

    it "renders a glossarist block from the legacy layout" do
      input = <<~TEXT
        = Document title
        Author
        :nodoc:
        :novalid:
        :no-isobib:
        :imagesdir: spec/assets

        == Section 1
        [glossarist,./spec/fixtures/dataset-legacy-concept-streams,concepts]
        ----
        {%- for concept in concepts %}
        ==== {{ concept.data.localizations['eng'].data.terms[0].designation }} / {{ concept.data.localizations['fra'].data.terms[0].designation }}
        {% endfor -%}
        ----
      TEXT
      document = Metanorma::Plugin::Glossarist::Model::Document.new(
        attributes: { "docfile" => "test.adoc" },
      )
      output = Metanorma::Plugin::Glossarist::Model::Source.new(document)
        .process(input)

      expect(output).to include(
        "absorption, atmospheric / absorption atmosphérique",
      )
      expect(output).to include("advection / advection")
    end
  end
end
