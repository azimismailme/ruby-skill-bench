# frozen_string_literal: true

require 'did_you_mean'

module SkillBench
  class Config
    # Reports unrecognized configuration keys without changing the loaded data.
    module UnknownKeys
      # Top-level keys whose values are passed to the configuration store.
      SCALAR_KEYS = %i[current_llm_provider max_execution_time allowed_commands allow_host_execution command_argument_constraints skill_sources].freeze

      TOP_LEVEL_KEYS = (SCALAR_KEYS + %i[provider config providers]).freeze
      CONFIG_KEYS = %i[api_key model max_iterations base_url request_path endpoint api_version location project_id allow_insecure_base_url].freeze
      WARNING_CONTEXT = :skill_bench_unknown_config_key_warnings
      private_constant :TOP_LEVEL_KEYS, :CONFIG_KEYS, :WARNING_CONTEXT

      # Warns for unknown top-level and config keys, never their values.
      #
      # @param path [String, Pathname] the config file
      # @param data [Object] the parsed config
      # @return [void]
      def self.call(path, data)
        return unless data.is_a?(Hash)

        warn_keys(path, data, TOP_LEVEL_KEYS)
        config = data[:config]
        warn_keys(path, config, CONFIG_KEYS, prefix: 'config.') if config.is_a?(Hash)
      end

      # De-duplicates warnings for each CLI command, which may read the same
      # file through both the loader and the validate command.
      #
      # @yield The CLI invocation
      # @return [Object] the block's result
      def self.once_per_command
        previous = Thread.current[WARNING_CONTEXT]
        Thread.current[WARNING_CONTEXT] = Set.new
        yield
      ensure
        Thread.current[WARNING_CONTEXT] = previous
      end

      # Finds unknown key names at one level and reports them.
      def self.warn_keys(path, data, known_keys, prefix: '')
        (data.keys - known_keys).each do |key|
          hint = suggestion_for(key, known_keys, prefix)
          name = (prefix + key.to_s).inspect
          warn_once(path, "unknown key #{name}.#{hint}", [prefix, key])
        end
      end
      private_class_method :warn_keys

      # Returns a hint for a misplaced model or a similar key at this level.
      def self.suggestion_for(key, known_keys, prefix)
        return ' Put it under config.' if prefix.empty? && key == :model

        correction = DidYouMean::SpellChecker.new(dictionary: known_keys.map(&:to_s)).correct(key.to_s).first
        correction ? " Did you mean #{(prefix + correction).inspect}?" : ''
      end
      private_class_method :suggestion_for

      # Uses the absolute path so that relative and absolute reads de-duplicate.
      def self.warn_once(path, message, key)
        file = File.expand_path(path)
        seen = Thread.current[WARNING_CONTEXT]
        return if seen && !seen.add?([file, key])

        warn "Warning: config file at #{file}: #{message}"
      end
      private_class_method :warn_once
    end
  end
end
