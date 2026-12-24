# frozen_string_literal: true

module Metanorma
  module Plugin
    module Glossarist
      module Liquid
        # The plugin's Liquid environment in the Ractor that renders.
        #
        # metanorma compiles documents in non-main Ractors, and Liquid's
        # process-global registration surface is closed there: the host hands a
        # worker a bare +Liquid::Environment.default+ holding only Liquid's
        # standard tags and filters, so a tag registered at load time is
        # unknown in a worker (+Liquid::SyntaxError+) and a filter registered
        # there silently no-ops (+Liquid::Strainer#invoke+ returns its argument
        # in lax mode). Adding the filter set to the handed environment is not
        # possible either: its strainer template is sealed, so
        # {::Liquid::Environment#register_filter} raises FrozenError, and a
        # worker may not subclass {::Liquid::StrainerTemplate} because its
        # inherited hook writes a class ivar.
        #
        # So a worker composes its own environment here, over a strainer
        # template whose filter set was completed at load time. The main Ractor
        # keeps rendering through +Liquid::Environment.default+, which is where
        # {WithGlossaristContext.register!} and
        # {CustomFilters::Filters.register!} put the plugin at load time.
        #
        # @see https://github.com/metanorma/metanorma-plugin-glossarist/issues/128
        module PluginEnvironment
          # Per-Ractor storage key of the plugin's environment.
          KEY = :metanorma_plugin_glossarist_liquid_environment

          # Everything the plugin's templates may call as a filter.
          FILTERS = [
            ::Liquid::StandardFilters,
            Metanorma::Plugin::Glossarist::Liquid::CustomFilters::Filters,
          ].freeze

          # The invokable filter method names of {FILTERS}, computed at load
          # time because a worker can neither read the class ivar Liquid would
          # build nor add a filter to it.
          FILTER_METHOD_NAMES = FILTERS.each_with_object(::Set.new) do |filter, acc|
            acc.merge(filter.public_instance_methods.map(&:to_s))
          end.freeze

          # Builds the strainer template every worker environment renders
          # through. Its filter set is complete before any worker spawns.
          def self.build_strainer_template
            klass = Class.new(::Liquid::StrainerTemplate)
            FILTERS.each { |filter| klass.include(filter) }
            names = Ractor.make_shareable(FILTER_METHOD_NAMES)
            filter_methods = Ractor.make_shareable(proc { names })
            klass.define_singleton_method(:filter_methods, &filter_methods)
            klass
          end
          private_class_method :build_strainer_template

          # The strainer template of a worker's environment.
          STRAINER_TEMPLATE = build_strainer_template

          class << self
            # The environment the current Ractor renders through.
            def current
              return ::Liquid::Environment.default if main_ractor?

              Ractor.current[KEY] ||= build
            end

            # A worker's environment: the plugin's tag registered on this
            # Ractor's own environment (writing +tags+ is per-environment, so
            # it is safe where a worker runs), over the load-time filter set.
            def build
              environment = ::Liquid::Environment.new
              environment.register_tag(WithGlossaristContext::TAG_NAME,
                                       WithGlossaristContext)
              environment.strainer_template = STRAINER_TEMPLATE
              environment
            end

            private

            def main_ractor?
              Ractor.current == Ractor.main
            end
          end
        end
      end
    end
  end
end
