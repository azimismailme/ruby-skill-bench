# frozen_string_literal: true

require 'json'
require_relative 'command_settings'
require_relative 'json_file'
require_relative 'unknown_keys'

module SkillBench
  class Config
    # Loads and normalizes evaluator JSON configuration files.
    class JsonLoader
      # Loads a JSON config file into a normalized hash.
      #
      # @param path [Pathname] path to the JSON configuration file
      # @return [Hash] result envelope with normalized configuration values
      def self.call(path)
        new(path).call
      end

      # Initializes the loader.
      #
      # @param path [Pathname] path to the JSON configuration file
      # @return [JsonLoader] a loader instance
      def initialize(path)
        @path = path
      end

      # Loads a JSON config file into a normalized hash.
      #
      # @return [Hash] result envelope with normalized configuration values
      def call
        data = JsonFile.read(@path)
        return warn_invalid_config unless data.is_a?(Hash)

        UnknownKeys.call(@path, data)
        warn_command_settings(data)
        success_data = data.slice(*UnknownKeys::SCALAR_KEYS).compact
        success_data[:current_llm_provider] ||= data[:provider] if data.key?(:provider)
        success(success_data.merge(providers: with_config_model(normalized_providers(data[:providers]), data)))
      rescue JSON::ParserError => e
        log_parse_error(e)
        failure('Failed to parse config file')
      rescue StandardError => e
        SkillBench::ErrorLogger.log_error(e, 'JsonLoader Error')
        failure(e.message)
      end

      private

      def warn_invalid_config
        warn "Warning: Config file at #{@path} is not a valid JSON hash. Skipping."
        failure('Config file is not a valid JSON hash')
      end

      # The values are kept, so that they override the home file and are refused
      # when a command runs.
      def warn_command_settings(data)
        CommandSettings.errors(data).each do |error|
          warn "Warning: config file at #{@path}: #{error}. Commands are refused while this value applies."
        end
      end

      def normalized_providers(providers_data)
        providers_data ||= {}
        return warn_invalid_providers unless providers_data.is_a?(Hash)

        providers_data.each_with_object({}) do |(provider, config), providers|
          if config.is_a?(Hash)
            providers[provider] = config
          else
            warn "Warning: provider '#{provider}' in config file at #{@path} is not a valid hash. Skipping."
          end
        end
      end

      # Adds the model under `config`, the shape `skill-bench init` writes, to its
      # provider. A model in the `providers` section wins.
      def with_config_model(providers, data)
        name = data[:provider].to_s.strip.to_sym
        config = data[:config]
        return providers if name.empty? || !config.is_a?(Hash) || !config[:model]

        providers.merge(name => { model: config[:model] }.merge(providers[name] || {}))
      end

      def warn_invalid_providers
        warn "Warning: 'providers' section in config file at #{@path} is not a valid hash. Skipping provider merge."
        {}
      end

      def log_parse_error(error)
        warn "Warning: Failed to parse config file: #{error.message}. Skipping it."
      end

      def success(config)
        { success: true, response: { config: config } }
      end

      def failure(message)
        { success: false, response: { error: { message: message } } }
      end
    end
  end
end
