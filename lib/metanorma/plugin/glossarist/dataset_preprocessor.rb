# frozen_string_literal: true

require "asciidoctor/reader"
require_relative "source_processor"

module Metanorma
  module Plugin
    module Glossarist
      # Asciidoctor front-end adapter: runs the shared SourceProcessor over
      # the reader's lines and hands the expanded source back to Asciidoctor.
      # The model front end drives the same processor through the Ceradoc
      # before_parse hook (see ModelHook).
      class DatasetPreprocessor < Asciidoctor::Extensions::Preprocessor
        # Asciidoctor reads the processor's class-level config on every
        # instantiation, and creates it on first read. A worker Ractor may
        # neither create nor read an unshareable class ivar, so pin it
        # shareable here, when this file loads in the main Ractor — a host
        # that seals before this class is first referenced would otherwise
        # leave it to the first worker to create.
        Ractor.make_shareable(config)

        def initialize(config = {})
          super
          @config = config
        end

        def process(document, reader)
          processor = SourceProcessor.new(document)
          @config[:file_system] = processor.file_system
          processed_doc = processor.process_lines(reader.lines)
          log(document, processed_doc) if processor.seen_glossarist?
          Asciidoctor::PreprocessorReader.new(document,
                                              processed_doc.split("\n"))
        end

        protected

        def log(doc, text)
          File.open("#{doc.attr('docfile')}.glossarist.log.txt",
                    "w:UTF-8") do |f|
            f.write(text)
          end
        end
      end
    end
  end
end
