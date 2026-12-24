# frozen_string_literal: true

require "asciidoctor"
require "liquid"

# Host-side Ractor seal for the glossarist conformance specs.
#
# metanorma compiles documents in non-main Ractors: before the workers spawn,
# the host seals Asciidoctor's and Liquid's process-global registries
# (Metanorma::Compile::RactorSeal, metanorma/metanorma#1887). The seal is not
# in a released metanorma yet (3.6.14), so the child Ruby processes of the
# *_ractor_spec.rb files install this minimal equivalent for the globals the
# glossarist plugin API reads, then spawn the worker Ractor.
#
# The Liquid filter set mirrors the host seal exactly: Liquid::StandardFilters
# plus the isodoc i18n filters, and nothing else. The host cannot know which
# filters a plugin registers, so including a plugin's filters here would make a
# conformance spec pass while the plugin still fails in a real worker.
#
# Everything here runs in the child process's main Ractor.
module RactorHostSeal
  module_function

  def install!
    install_context!
    seal_constants!(::Asciidoctor)
    seal_constants!(::Liquid)
    seal_constants!(::Glossarist)
    seal_constants!(::Metanorma::Plugin::Glossarist)
    seal_safe_mode!
    seal_processor_configs!
    seal_converter_factory!
    seal_extension_groups!
    seal_liquid!
    seal_liquid_drops!
    seal_liquid_condition!
    install_prepends!
  end

  # Metanorma::Context (lib/metanorma/context.rb on metanorma's Ractor branch)
  # is the per-Ractor home for mutable state; the host's worker-side seals
  # memoise their Liquid environment in it. 3.6.14 does not ship the class, so
  # provide the same surface for the child process.
  def install_context!
    return if defined?(::Metanorma::Context)

    require File.expand_path("metanorma/ractor_context_stub", __dir__)
  end

  # A worker Ractor may only read shareable constants: deep-freeze the
  # unfrozen data constants in the namespace tree.
  def seal_constants!(root)
    queue = [root]
    seen = {}
    until queue.empty?
      mod = queue.shift
      next if seen[mod]

      seen[mod] = true
      mod.constants(false).each do |name|
        next if mod.autoload?(name)

        value = constant_value(mod, name) or next
        if value.is_a?(Module)
          queue << value if value.name&.start_with?("#{root.name}::")
        elsif !Ractor.shareable?(value)
          begin
            Ractor.make_shareable(value)
          rescue Ractor::Error
            # A tolerant walk: a worker reading an unserialisable constant
            # raises on its own.
            nil
          end
        end
      end
    end
  end

  def constant_value(mod, name)
    mod.const_get(name, false)
  rescue NameError, LoadError
    nil
  end

  def seal_safe_mode!
    names = {}
    ::Asciidoctor::SafeMode.constants(false).each do |const|
      names[::Asciidoctor::SafeMode.const_get(const, false)] =
        const.to_s.downcase
    end
    ::Asciidoctor::SafeMode.instance_variable_set(
      :@names_by_value, Ractor.make_shareable(names.freeze)
    )
  end

  def seal_processor_configs!
    queue = [::Asciidoctor::Extensions::Processor]
    until queue.empty?
      klass = queue.shift
      queue.concat(klass.subclasses)
      Ractor.make_shareable(klass.config)
    end
  end

  def seal_converter_factory!
    table = {}
    ::Asciidoctor::Converter::DefaultFactory::PROVIDED.each_key do |name|
      table[name] = ::Asciidoctor::Converter.for(name)
    end
    ::Asciidoctor::Converter.converters.each do |name, converter|
      table[name] = converter
    end
    ::Asciidoctor::BACKEND_ALIASES.each do |name, target|
      table[name] = table[target] if table.key?(target)
    end
    const_set(:CONVERTERS, Ractor.make_shareable(table.freeze))
  end

  def seal_extension_groups!
    ::Asciidoctor::Extensions.groups
    Ractor.make_shareable(
      ::Asciidoctor::Extensions.instance_variable_get(:@groups),
    )
  end

  # Liquid::Environment and Liquid::StrainerTemplate build paths write class
  # ivars, which only the main Ractor may do: pre-build the worker strainer
  # template class here and give every worker its own Environment over it.
  def seal_liquid!
    klass = Class.new(::Liquid::StrainerTemplate)
    filters = [::Liquid::StandardFilters]
    filters << ::IsoDoc::I18n::Liquid if defined?(::IsoDoc::I18n::Liquid)
    filters.each { |filter| klass.include(filter) }
    method_names = filters.each_with_object(::Set.new) do |filter, acc|
      acc.merge(filter.public_instance_methods.map(&:to_s))
    end.freeze
    const_set(:LIQUID_FILTER_METHODS, method_names)
    filter_methods = Ractor.make_shareable(proc do
      RactorHostSeal::LIQUID_FILTER_METHODS
    end)
    klass.define_singleton_method(:filter_methods, &filter_methods)
    @liquid_strainer_class = klass
  end

  def liquid_strainer_class
    @liquid_strainer_class
  end

  # Liquid::Drop.invokable_methods memoizes the whitelist Set on the drop class
  # on first invocation; a worker may not set that class ivar (Liquid swallows
  # the error and renders "Liquid error: internal"). Prime and freeze the
  # whitelist for every drop that is loaded when the seal runs — which is why
  # the plugin resolves its own drops at load time.
  def seal_liquid_drops!
    ObjectSpace.each_object(Class) do |klass|
      next unless klass < ::Liquid::Drop
      next unless klass.respond_to?(:invokable_methods)

      Ractor.make_shareable(klass.invokable_methods)
    end
  end

  def seal_liquid_condition!
    @sealed_operators = Ractor.make_shareable(::Liquid::Condition.operators)
    @sealed_literals = Ractor.make_shareable(
      ::Liquid::Condition.class_variable_get(:@@method_literals),
    )
  end

  def sealed_operators
    @sealed_operators
  end

  def sealed_literals
    @sealed_literals
  end

  def install_prepends!
    ::Asciidoctor::Converter.singleton_class.prepend(ConverterFactorySeal)
    ::Asciidoctor::Extensions.singleton_class.prepend(ExtensionsSeal)
    ::Asciidoctor::LoggerManager.singleton_class.prepend(LoggerManagerSeal)
    ::Asciidoctor::SafeMode.singleton_class.prepend(SafeModeSeal)
    ::Liquid::Environment.prepend(LiquidEnvironmentSeal)
    ::Liquid::Environment.singleton_class.prepend(LiquidEnvironmentSeal)
    ::Liquid::Condition.singleton_class.prepend(LiquidConditionSeal)
  end

  # Worker-side converter lookup: DefaultFactory keeps @@registry in class
  # variables, which a worker may not read.
  module ConverterFactorySeal
    def for(backend)
      return super if Ractor.current == Ractor.main

      RactorHostSeal::CONVERTERS.fetch(backend) do
        RactorHostSeal::CONVERTERS["html5"]
      end
    end
  end

  module ExtensionsSeal
    def groups
      return super if Ractor.current == Ractor.main

      ::Asciidoctor::Extensions.instance_variable_get(:@groups)
    end
  end

  module LoggerManagerSeal
    def logger
      return super if Ractor.current == Ractor.main

      Ractor.current[:metanorma_host_logger] ||= ::Asciidoctor::NullLogger.new
    end
  end

  module SafeModeSeal
    def name_for_value(value)
      return super if Ractor.current == Ractor.main

      ::Asciidoctor::SafeMode.instance_variable_get(:@names_by_value)[value]
    end
  end

  # Worker-side Liquid::Environment.default and Environment.new, served from
  # Metanorma::Context exactly as the host seal serves them.
  module LiquidEnvironmentSeal
    def default
      return super if Ractor.current == Ractor.main

      ::Metanorma::Context.current.fetch(:metanorma_liquid_environment) do
        ::Liquid::Environment.new
      end
    end

    # In the main Ractor Liquid's own initializer applies unchanged; a
    # worker cannot run it (it builds a strainer template class, writing a
    # class ivar), so it gets the sealed one.
    def initialize
      if Ractor.current == Ractor.main
        super
      else
        initialize_worker_environment
      end
    end

    private

    def initialize_worker_environment
      @tags = ::Liquid::Tags::STANDARD_TAGS.dup
      @error_mode = :lax
      @strainer_template = RactorHostSeal.liquid_strainer_class
      @exception_renderer = ->(exception) { exception }
      @file_system = ::Liquid::BlankFileSystem.new
      @default_resource_limits = ::Liquid::Const::EMPTY_HASH
      @strainer_template_class_cache = {}
    end
  end

  # Liquid::Condition keeps its operator table in class variables, which a
  # non-main Ractor cannot read.
  module LiquidConditionSeal
    def operators
      return super if Ractor.current == Ractor.main

      RactorHostSeal.sealed_operators
    end

    def parse_expression(parse_context, markup, safe: false)
      return super if Ractor.current == Ractor.main

      literal = RactorHostSeal.sealed_literals[markup]
      literal || parse_context.parse_expression(markup, safe: safe)
    end
  end
end
