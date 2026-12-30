# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

module SkillBench
  class Config
    class JsonLoaderTest < Minitest::Test
      def test_loads_scalar_values_and_provider_hashes
        with_config_file(
          current_llm_provider: 'gemini',
          max_execution_time: 45,
          allowed_commands: ['ruby'],
          allow_host_execution: true,
          providers: { gemini: { location: 'us-east1' } }
        ) do |path|
          result = JsonLoader.call(path)
          config = result[:response][:config]

          assert result[:success]
          assert_equal 'gemini', config[:current_llm_provider]
          assert_equal 45, config[:max_execution_time]
          assert_equal ['ruby'], config[:allowed_commands]
          assert config[:allow_host_execution]
          assert_equal({ gemini: { location: 'us-east1' } }, config[:providers])
        end
      end

      def test_missing_providers_returns_empty_provider_hash_without_warning
        with_config_file(max_execution_time: 45) do |path|
          _, stderr = capture_io do
            @result = JsonLoader.call(path)
          end
          @config = @result[:response][:config]

          assert_empty stderr
          assert @result[:success]
          assert_equal({}, @config[:providers])
        end
      end

      def test_non_hash_provider_entry_is_skipped
        with_config_file(providers: { openai: 'not-a-hash', gemini: { model: 'gemini-pro' } }) do |path|
          _, stderr = capture_io do
            @result = JsonLoader.call(path)
          end
          @config = @result[:response][:config]

          assert_match(/provider 'openai'.*not a valid hash/, stderr)
          assert @result[:success]
          assert_equal({ gemini: { model: 'gemini-pro' } }, @config[:providers])
        end
      end

      def test_config_model_goes_to_the_named_provider
        {
          { provider: ' anthropic ', config: { model: 'm' } } => { anthropic: { model: 'm' } },
          { provider: 'anthropic', config: { model: 'm' }, providers: { anthropic: { model: 'wins' } } } => { anthropic: { model: 'wins' } },
          { provider: 5, config: { model: 'm' } } => { '5': { model: 'm' } },
          { provider: ' ', config: { model: 'm' } } => {},
          { provider: 'anthropic', config: 'not-a-hash' } => {}
        }.each do |payload, providers|
          with_config_file(payload) do |path|
            result = JsonLoader.call(path)

            assert result[:success]
            assert_equal providers, result[:response][:config][:providers]
          end
        end
      end

      def test_nil_scalar_values_are_compacted
        with_config_file(current_llm_provider: nil, max_execution_time: 45) do |path|
          result = JsonLoader.call(path)
          config = result[:response][:config]

          assert result[:success]
          refute_includes config, :current_llm_provider
          assert_equal 45, config[:max_execution_time]
        end
      end

      def test_invalid_json_returns_empty_hash
        with_raw_config('invalid { json') do |path|
          _, stderr = capture_io do
            @result = JsonLoader.call(path)
          end

          assert_match(/Failed to parse config file/, stderr)
          refute @result[:success]
          assert_equal 'Failed to parse config file', @result[:response][:error][:message]
        end
      end

      def test_wrong_typed_command_setting_warns_with_file_and_name_only
        with_config_file(allow_host_execution: 'secret-value', allowed_commands: 'other-secret') do |path|
          result = nil
          _, stderr = capture_io { result = JsonLoader.call(path) }

          assert result[:success]
          assert_includes stderr, path.to_s
          assert_includes stderr, "'allow_host_execution' must be true or false"
          assert_includes stderr, "'allowed_commands' must be an array"
          refute_includes stderr, 'secret'
          # Kept, so that it still overrides the value from the home file.
          assert_equal 'secret-value', result[:response][:config][:allow_host_execution]
        end
      end

      def test_warns_for_unknown_top_level_and_nested_config_keys_without_values
        with_config_file(
          provider: 'mock',
          max_exection_time: 5,
          model: 'sk-test-never-print-value',
          config: { modle: 'sk-test-never-print-nested-value', zzzzzzz: true }
        ) do |path|
          result = nil
          stdout, stderr = capture_io { result = JsonLoader.call(path) }

          assert result[:success]
          assert_empty stdout
          assert_equal 4, stderr.lines.size
          assert(stderr.lines.all? { |line| line.include?(path.to_s) })
          assert_match(/max_exection_time.*max_execution_time/, stderr)
          assert_match(/config\.modle.*config\.model/, stderr)
          assert_match(/unknown key "model".*under config/, stderr)
          assert_match(/config\.zzzzzzz/, stderr)
          refute_includes stderr, 'sk-test-never-print'
        end
      end

      def test_all_documented_keys_are_accepted
        section = File.read(File.expand_path('../../../docs/configuration.md', __dir__))
                      .split('## Keys in skill-bench.json', 2).last.split('## Precedence', 2).first
        top_table, nested_table = section.split('Inside `config`:', 2)
        payload = documented_keys(top_table).merge(config: documented_keys(nested_table))

        with_config_file(payload) do |path|
          _, stderr = capture_io { JsonLoader.call(path) }

          assert_empty stderr
        end
      end

      def test_example_and_init_configs_have_no_unknown_key_warnings
        example_path = File.expand_path('../../../skill-bench.example.json', __dir__)
        _, stderr = capture_io { JsonLoader.call(example_path) }

        assert_empty stderr
        Dir.mktmpdir do |dir|
          Dir.chdir(dir) do
            (Clients::ProviderSchemas.names + [:mock]).each do |provider|
              Commands::Init.run(provider: provider, force: true)
              _, warnings = capture_io { JsonLoader.call(Config::CONFIG_FILENAME) }

              assert_empty warnings, "Unexpected warning for #{provider}"
            end
          end
        end
      end

      def test_does_not_warn_for_user_defined_map_keys
        with_config_file(
          providers: { custom_provider: { custom_option: 'value' } },
          skill_sources: { my_skills: 'skills' },
          command_argument_constraints: { 'my-command': ['--flag'] }
        ) do |path|
          _, stderr = capture_io { JsonLoader.call(path) }

          assert_empty stderr
        end
      end

      def test_home_config_is_checked_when_reset_loads_it
        Dir.mktmpdir do |dir|
          Dir.stubs(:home).returns(dir)
          path = File.join(dir, Config::CONFIG_FILENAME)
          File.write(path, { max_exection_time: 17, config: { modle: 'sk-test-home-value' } }.to_json)
          _, stderr = capture_io { Config.reset }

          assert_equal 2, stderr.lines.size
          assert(stderr.lines.all? { |line| line.include?(path) })
          assert_match(/max_exection_time.*max_execution_time/, stderr)
          assert_match(/config\.modle.*config\.model/, stderr)
          refute_includes stderr, 'sk-test-home-value'
        end
      end

      private

      def documented_keys(table)
        keys = table.lines.grep(/^\| `/).flat_map do |line|
          line.split('|')[1].scan(/`([a-z_]+)`/).flatten
        end
        keys.to_h { |key| [key.to_sym, nil] }
      end

      def with_config_file(payload, &)
        with_raw_config(payload.to_json, &)
      end

      def with_raw_config(content)
        Dir.mktmpdir do |dir|
          path = Pathname.new(dir).join(Config::CONFIG_FILENAME)
          File.write(path, content)

          yield path
        end
      end
    end
  end
end
