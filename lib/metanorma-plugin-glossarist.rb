# frozen_string_literal: true

require "metanorma/plugin/glossarist/version"
require "glossarist"

module Metanorma
  module Plugin
    module Glossarist
      TEMPLATES_DIR = File.join(File.dirname(__FILE__), "metanorma",
                                "plugin", "glossarist", "liquid_templates").freeze

      autoload :BibliographyRenderer,
               "metanorma/plugin/glossarist/bibliography_renderer"
      autoload :ConceptFilter, "metanorma/plugin/glossarist/concept_filter"
      autoload :ConceptPathResolver,
               "metanorma/plugin/glossarist/concept_path_resolver"
      autoload :DatasetPreprocessor,
               "metanorma/plugin/glossarist/dataset_preprocessor"
      autoload :DatasetRegistry, "metanorma/plugin/glossarist/dataset_registry"
      autoload :Document, "metanorma/plugin/glossarist/document"
      autoload :DocumentCitations,
               "metanorma/plugin/glossarist/document_citations"
      autoload :FieldFilter, "metanorma/plugin/glossarist/field_filter"
      autoload :LegacyConceptStreams,
               "metanorma/plugin/glossarist/legacy_concept_streams"
      autoload :Liquid, "metanorma/plugin/glossarist/liquid"
      autoload :LiquidRendering, "metanorma/plugin/glossarist/liquid_rendering"
      autoload :MentionExtractor,
               "metanorma/plugin/glossarist/mention_extractor"
      autoload :NonVerbalFormatters,
               "metanorma/plugin/glossarist/non_verbal_formatters"
      autoload :NonVerbalRenderer,
               "metanorma/plugin/glossarist/non_verbal_renderer"
      autoload :PubidNormalization,
               "metanorma/plugin/glossarist/pubid_normalization"
      autoload :Sanitize, "metanorma/plugin/glossarist/sanitize"
      autoload :SectionCascade, "metanorma/plugin/glossarist/section_cascade"
      autoload :SectionFilter, "metanorma/plugin/glossarist/section_filter"
      autoload :SectionMembership,
               "metanorma/plugin/glossarist/section_membership"
      autoload :SectionRenderer, "metanorma/plugin/glossarist/section_renderer"
      autoload :SourceProcessor, "metanorma/plugin/glossarist/source_processor"
      autoload :TemplateRenderer,
               "metanorma/plugin/glossarist/template_renderer"
    end
  end
end

Metanorma::Plugin::Glossarist::Liquid::PolyfillIndexedAccess.apply!
Metanorma::Plugin::Glossarist::Liquid::WithGlossaristContext.register!
Metanorma::Plugin::Glossarist::Liquid::CustomFilters::Filters.register!

# Resolve the plugin's Liquid environment now, in the main Ractor: it builds
# the strainer template a worker renders through, and building one is a
# main-Ractor operation (see Liquid::PluginEnvironment). Leaving it to the
# first render would fire the autoload inside a worker, where it raises.
Metanorma::Plugin::Glossarist::Liquid::PluginEnvironment

# Liquid memoises each drop's invokable-method whitelist in a class ivar on
# first invocation, and a worker Ractor may not write one: Liquid renders
# "Liquid error: internal" instead of the concept. The host's seal primes and
# freezes that whitelist for every drop that exists when it runs
# (Metanorma::Compile::RactorSeal.seal_liquid_drops!), so the plugin's drops
# have to be loaded before the seal does.
Metanorma::Plugin::Glossarist::Liquid::ManagedConceptDrop
Metanorma::Plugin::Glossarist::Liquid::ManagedConceptDataDrop
Metanorma::Plugin::Glossarist::Liquid::LocalizationCollectionDrop

require_relative "metanorma/plugin/glossarist/model_hook"
