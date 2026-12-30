# frozen_string_literal: true

module Metanorma
  module Plugin
    module Glossarist
      module Model
        # The document context the plugin's source processor reads in the
        # model front end: the document attributes (the docfile, shared with
        # the source parse and its includes) and the path resolver surface
        # the plugin's relative_file_path calls.
        #
        # One instance is held per source parse by Model::Source, stored in
        # the source parse's shared attributes so the document and its
        # includes read the same docfile.
        class Document
          attr_reader :attributes

          def initialize(attributes: {})
            @attributes = attributes
          end

          # The path resolver surface the plugin's relative_file_path calls:
          # resolve +file+ against +base+, with a relative +base+ taken
          # against the process working directory (as Asciidoctor's
          # PathResolver does for a relative docfile).
          def path_resolver
            self
          end

          def system_path(file, base = nil)
            File.expand_path(file.to_s,
                             base.to_s.empty? ? "." : base.to_s)
          end

          def attr(name)
            key = name.to_s
            attributes[key] || attributes[key.tr("-", "_")] ||
              attributes[key.tr("_", "-")]
          end
        end
      end
    end
  end
end
