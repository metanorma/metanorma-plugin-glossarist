# frozen_string_literal: true

module Metanorma
  module Plugin
    module Glossarist
      # Datasets written by glossarist 2.3-era tools: one multi-document
      # YAML stream per concept under +concept/+, the localized concepts
      # first and the main concept last. GlossaryStore (glossarist 2.14)
      # recognizes neither that directory nor that document order, so each
      # file is read as its first document alone — a bare localization
      # without its siblings. This loader reads such streams through
      # glossarist's own ConceptDocument in either document order.
      module LegacyConceptStreams
        CONCEPT_DIR = "concept"
        DOCUMENT_START = /^(?=---[ \t]*\r?$)/

        class << self
          # Returns the managed concepts of a +concept/+-directory dataset
          # of multi-document streams that GlossaryStore would misread, or
          # nil when +path+ is not such a dataset, so that the regular
          # loader applies (it reads single-document +concept/+ files —
          # with a +localized_concept/+ directory — as a package).
          def load(path)
            dir = File.join(path, CONCEPT_DIR)
            return nil unless File.directory?(dir)
            return nil if File.exist?(File.join(path, "metadata.yaml"))

            files = Dir.glob(File.join(dir, "*.{yaml,yml}"))
            return nil unless files.any? { |file| stream?(file) }

            files.filter_map { |file| concept_from_file(file) }
          end

          def stream?(file)
            File.read(file, encoding: "utf-8").split(DOCUMENT_START).size > 2
          end

          def concept_from_file(file)
            raw = File.read(file, encoding: "utf-8")
            doc_class = ::Glossarist::ConceptDocument.for_version(version_of(raw))
            doc = doc_class.from_yamls(ordered_stream(raw))
            concept = doc.concept
            return nil unless concept&.data&.id

            Array(doc.localizations).each { |l10n| concept.add_localization(l10n) }
            concept
          rescue Psych::SyntaxError, Lutaml::Model::InvalidFormatError
            nil
          end

          # Puts the main concept first by moving whole documents: the text
          # is only split on document separators, the documents themselves
          # are parsed by glossarist.
          def ordered_stream(raw)
            prefix, *documents = raw.split(DOCUMENT_START)
            return raw if documents.size < 2

            main = documents.index { |document| main_concept?(document) }
            return raw if main.nil? || main.zero?

            [prefix, documents[main],
             *documents.reject.with_index { |_, i| i == main }].join
          end

          def main_concept?(document)
            hash = YAML.safe_load(document, permitted_classes: [Date, Time])
            hash.is_a?(Hash) && hash["data"].is_a?(Hash) &&
              !hash["data"].key?("language_code")
          rescue Psych::SyntaxError
            false
          end

          def version_of(raw)
            (m = raw.match(/^schema_version:\s*['"]?v?(\d)/)) ? m[1] : "2"
          end
        end
      end
    end
  end
end
