# frozen_string_literal: true

module Metanorma
  module Plugin
    module Glossarist
      module LiquidRendering
        DEFAULT_PATTERNS = ["%s.liquid", "_%s.liquid"].freeze
        DOCUMENT_PATTERNS = ["%s.liquid", "_%s.liquid", "_%s.adoc"].freeze

        # Templates are parsed once per distinct source: rendering a large
        # vocabulary parses the same template thousands of times otherwise.
        # Liquid::Template is reusable across renders; errors accumulate on
        # the instance, so they are reset per render.
        #
        # The environment is the plugin's, per Ractor: the tags and filters
        # registered at load time live on the main Ractor's default
        # environment only, and a worker's default environment is the bare one
        # the host hands it (see Liquid::PluginEnvironment).
        def self.cached_template(content)
          cache = (Ractor.current[:glossarist_parsed_templates] ||= {})
          cache[content] ||= ::Liquid::Template.parse(
            content, environment: Liquid::PluginEnvironment.current
          )
        end

        def self.render(content, include_paths:, patterns: DEFAULT_PATTERNS,
                        assigns: {}, registry: nil)
          template = cached_template(content)
          template.registers[:file_system] =
            Liquid::LocalFileSystem.new(include_paths, patterns)
          template.registers[:dataset_registry] = registry if registry
          template.errors.clear
          rendered = template.render(assigns)
          raise_first_error(template)
          rendered
        end

        def self.raise_first_error(template)
          return unless template.errors.any?

          error = template.errors.first
          raise error.cause || error
        end
      end
    end
  end
end
