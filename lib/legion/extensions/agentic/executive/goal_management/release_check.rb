# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/logging'
require 'legion/extensions/agentic/executive/version'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # Only field presence can be established from these three artifacts.
          # A correct prediction of a broken reader is a successful measurement.
          module ReleaseCheck
            METHODS = %w[fixture_replay contract_diff].freeze
            FOCI = %w[upgrade rollback].freeze
            FIELD = /\A[a-zA-Z_][a-zA-Z0-9_.-]{0,63}\z/

            class << self
              include Legion::JSON::Helper
              include Legion::Logging::Helper

              def predict(input:, method:, **)
                return { status: :rejected, reason: :invalid_input } unless prediction_input?(input)
                return { status: :rejected, reason: :invalid_method } unless METHODS.include?(method)

                fields = method == 'fixture_replay' ? input[:fixture_fields] : input[:contract_fields]
                { status: :predicted, method: method, missing_fields: missing_fields(required: input[:required], fields: fields) }
              end

              def prediction_inputs(document:, focus:, **)
                return [] unless prediction_document?(document: document, focus: focus)

                trials = document[:trials]
                return [] unless trials.all? { |trial| prediction_trial?(trial) }
                return [] unless %i[occurrence_ref observed_ref].all? { |key| trials.map { |row| row[key] }.uniq.size == trials.size }

                freeze_prediction(trials.map { |trial| trial.except(:occurrence_ref, :observed_ref) })
              end

              def operation_descriptors(scope:, **)
                source = { gem: 'lex-agentic-executive', version: Legion::Extensions::Agentic::Executive::VERSION,
                           revision: nil, digest: Digest::SHA256.file(__FILE__).hexdigest }
                freeze_prediction(METHODS.map do |method|
                  fixture = method == 'fixture_replay'
                  { provider_key: method, behavior: { id: 'release.missing_fields', version: 1 },
                    description: fixture ? 'Predict required fields absent from fixture fields.' : 'Predict required fields absent from contract declarations.',
                    inputs: { required: '1-64 distinct case-sensitive field names', fixture_fields: '0-64 fixture field names',
                              contract_fields: '0-64 declared field names', stages: 'Ordered active fixture or contract stages' },
                    outputs: { status: 'predicted or rejected', method: method, missing_fields: 'Sorted required fields absent from this stage' },
                    effects: [], limitations: ['Field presence only; no observations or expected answers are read.',
                                               'Describes its own stage even when inactive; cannot establish whole-process fitness.'],
                    source: source, availability: :available, scope: scope }
                end)
              end

              def valid?(document:, focus:, **)
                observation_ids(document: document, focus: focus).any?
              end

              # The host can check for fresh observations before admitting the job.
              # The v1 format fits one atomic batch of at most 128 receipts.
              def observation_ids(document:, focus:, **)
                return [] unless FOCI.include?(focus) && document.is_a?(Hash)
                return [] unless document.size == 3 && document[:task] == 'release_review' && document[:focus] == focus

                trials = document[:trials]
                return [] unless trials.is_a?(Array) && trials.size.between?(1, 64) && trials.all? { |trial| valid_trial?(trial) }

                ids = trials.map { |trial| observation_id(trial) }
                ids.uniq.size == ids.size ? ids.freeze : []
              end

              def measure(document:, focus:, preferred: nil, **)
                ids = observation_ids(document: document, focus: focus)
                if ids.empty?
                  log.warn '[executive] action=measure status=rejected reason=invalid_document'
                  return []
                end
                if preferred && !METHODS.include?(preferred)
                  log.warn '[executive] action=measure status=rejected reason=invalid_method'
                  return []
                end

                # Evaluate the selected method first and the alternative against
                # the same observation. A tie cannot manufacture a preference.
                order = preferred ? [preferred] | METHODS : METHODS
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                results = document[:trials].each_with_index.flat_map do |trial, index|
                  id = ids.fetch(index)
                  required = trial.fetch(:required).sort
                  fixture_fields = trial.fetch(:fixture).keys.map(&:to_s)
                  observed = required - trial.fetch(:observed).keys.map(&:to_s)
                  order.map do |method|
                    fields = method == 'fixture_replay' ? fixture_fields : trial.fetch(:contract)
                    predicted = missing_fields(required: required, fields: fields)
                    { observation_id: id, method: method, source: 'verified', verified: true, success: predicted == observed }.freeze
                  end
                end.freeze
                elapsed_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
                log.debug { "[executive] action=measure comparisons=#{results.size} elapsed_ms=#{elapsed_ms}" }
                results
              end

              private

              def prediction_document?(document:, focus:)
                return false unless document.is_a?(Hash) && document.size == 4 && (document.keys - %i[v task focus trials]).empty? && document[:v] == 2
                return false unless FOCI.include?(focus) && document[:focus] == focus && document[:task] == 'release_review'

                document[:trials].is_a?(Array) && document[:trials].size.between?(1, 64)
              end

              def prediction_trial?(trial)
                trial.is_a?(Hash) && trial.size == 6 && (trial.keys - %i[occurrence_ref required fixture_fields contract_fields stages observed_ref]).empty? &&
                  %i[occurrence_ref observed_ref].all? { |key| prediction_reference?(trial[key]) } &&
                  prediction_input?(trial.except(:occurrence_ref, :observed_ref))
              end

              def missing_fields(required:, fields:)
                (required - fields).sort
              end

              def prediction_input?(input)
                return false unless input.is_a?(Hash) && input.size == 4 && (input.keys - %i[required fixture_fields contract_fields stages]).empty?
                return false unless fields?(input[:required]) && %i[fixture_fields contract_fields].all? { |key| prediction_fields?(input[key]) }

                stages = input[:stages]
                stages.is_a?(Array) && stages.any? && stages.uniq == stages && (stages - %w[fixture contract]).empty?
              end

              def prediction_fields?(fields)
                fields.is_a?(Array) && fields.size <= 64 && (fields.empty? || fields?(fields))
              end

              def prediction_reference?(value)
                value.is_a?(String) && value.ascii_only? && value.bytesize.between?(1, 128) && !value.strip.empty?
              end

              def freeze_prediction(value)
                case value
                when Hash then value.to_h { |key, item| [key, freeze_prediction(item)] }.freeze
                when Array then value.map { |item| freeze_prediction(item) }.freeze
                when String then value.dup.freeze
                else value.freeze
                end
              end

              # Reordering fields or changing an unrelated value or prediction
              # never creates another independent observation.
              def observation_id(trial)
                required = trial.fetch(:required).sort
                present = required & trial.fetch(:observed).keys.map(&:to_s)
                Digest::SHA256.hexdigest(json_dump([required, present])).freeze
              end

              def valid_trial?(trial)
                return false unless trial.is_a?(Hash) && trial.size == 4

                fields?(trial[:required]) && fields?(trial[:contract]) && record?(trial[:fixture]) && record?(trial[:observed])
              end

              def fields?(fields)
                fields.is_a?(Array) && fields.size.between?(1, 64) &&
                  fields.all? { |field| field.is_a?(String) && field.ascii_only? && FIELD.match?(field) } && fields.uniq.size == fields.size
              end

              def record?(record)
                return false unless record.is_a?(Hash) && record.size.between?(1, 64) && record.keys.all?(Symbol)
                return false unless fields?(record.keys.map(&:to_s))

                record.values.all? do |value|
                  case value
                  when Integer, TrueClass, FalseClass, NilClass then true
                  when Float then value.finite?
                  when String then value.valid_encoding?
                  else false
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
