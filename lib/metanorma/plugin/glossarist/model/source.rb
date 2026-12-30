# frozen_string_literal: true

require_relative "../source_processor"

module Metanorma
  module Plugin
    module Glossarist
      module Model
        # Source-text preprocessing for the model front end.
        #
        # One instance is kept per source parse (stored in the source
        # context's shared attributes by ModelHook), so the directive
        # processor's state — registered datasets, rendered concepts,
        # heading depth, existing bibliography anchors — spans the document
        # and its includes, as it does in the Asciidoctor front end.
        class Source
          def initialize(document)
            @document = document
          end

          def process(text)
            processor.process(text)
          end

          private

          def processor
            @processor ||= SourceProcessor.new(@document)
          end
        end
      end
    end
  end
end
