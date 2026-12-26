# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/logging'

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
                  fixture = trial.fetch(:fixture).transform_keys(&:to_s)
                  observed = required - trial.fetch(:observed).keys.map(&:to_s)
                  order.map do |method|
                    predicted = case method
                                when 'fixture_replay' then required.reject { |field| fixture.key?(field) }
                                when 'contract_diff' then required - trial.fetch(:contract)
                                end
                    { observation_id: id, method: method, source: 'verified', verified: true, success: predicted == observed }.freeze
                  end
                end.freeze
                elapsed_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
                log.debug { "[executive] action=measure comparisons=#{results.size} elapsed_ms=#{elapsed_ms}" }
                results
              end

              private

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
