# frozen_string_literal: true

# Spec-only stand-in for Metanorma::Context (metanorma/metanorma branch
# fix/noko-moxml-1872, lib/metanorma/context.rb), which the released metanorma
# 3.6.14 does not ship yet. Same surface the host's worker-side seals use:
# a per-Ractor memo with #fetch, #reset! and #synchronize.
module Metanorma
  class Context
    CONTEXT_KEY = :__metanorma_context__

    def initialize
      @memo = {}
      @mutexes = {}
    end

    def fetch(key)
      return @memo[key] if @memo.key?(key)

      @memo[key] = yield
    end

    def reset!(key)
      @memo.delete(key)
      nil
    end

    def synchronize(key, &)
      (@mutexes[key] ||= Mutex.new).synchronize(&)
    end

    class << self
      def current
        Ractor.current[CONTEXT_KEY] ||= new
      end

      def current=(context)
        Ractor.current[CONTEXT_KEY] = context
      end
    end
  end
end
