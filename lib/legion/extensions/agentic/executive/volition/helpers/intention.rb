# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/volition/helpers/constants'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Helpers
            # Builds and validates intention data and copied source context.
            module Intention
              extend self

              def valid_source?(source:, **)
                return false unless source.is_a?(Hash) && source.size == 4 && (source.keys - %i[kind wonder_id domain source_trace_ids]).empty?
                return false unless source[:kind] == 'wonder'
                return false unless wonder_id?(id: source[:wonder_id])
                return false unless source[:domain].is_a?(String) && source[:domain].ascii_only? && source[:domain].match?(/\A[a-z][a-z0-9_.-]{0,63}\z/)

                trace_ids?(refs: source[:source_trace_ids])
              end

              def wonder_id?(id:, **)
                id.is_a?(String) && id.ascii_only? && id.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/)
              end

              def trace_ids?(refs:, **)
                refs.is_a?(Array) && refs.size <= 64 && refs.uniq.size == refs.size &&
                  refs.all? { |ref| ref.is_a?(String) && ref.ascii_only? && ref.bytesize.between?(1, 128) && !ref.strip.empty? }
              end

              def copy_source(source:, **)
                return unless valid_source?(source: source)

                source.to_h do |key, value|
                  [key, value.is_a?(Array) ? value.map { |ref| ref.dup.freeze }.freeze : value.dup.freeze]
                end.freeze
              end

              def new_intention(drive:, domain:, goal:, salience:, context: {}, **)
                {
                  intention_id: SecureRandom.hex(8),
                  drive:        drive.to_sym,
                  domain:       domain.to_sym,
                  goal:         goal,
                  salience:     salience.clamp(0.0, 1.0),
                  state:        :active,
                  created_at:   Time.now.utc,
                  age_ticks:    0,
                  context:      context
                }
              end

              def decay(intention)
                new_salience = [intention[:salience] - Legion::Extensions::Agentic::Executive.settings[:volition][:intention_decay], 0.0].max
                intention.merge(salience: new_salience, age_ticks: intention[:age_ticks] + 1)
              end

              def reinforce(intention, amount: Legion::Extensions::Agentic::Executive.settings[:volition][:reinforcement], **)
                new_salience = [intention[:salience] + amount, 1.0].min
                intention.merge(salience: new_salience)
              end

              def expired?(intention)
                values = Legion::Extensions::Agentic::Executive.settings[:volition]
                intention[:age_ticks] >= values[:max_intention_age] || intention[:salience] < values[:intention_floor]
              end

              def active?(intention)
                intention[:state] == :active && !expired?(intention)
              end

              def drive_label(drive)
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Constants::DRIVE_LABELS[drive.to_sym] || drive.to_s
              end

              def accepted_sources(pushed, current)
                (pushed + [current]).compact.uniq { |entry| entry[:intention_id] }.each_with_object({}) do |entry, sources|
                  next unless Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.active?(entry)

                  source = Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.copy_source(source: entry.dig(:context, :source))
                  sources[entry[:intention_id].dup.freeze] = source if source
                end.freeze
              end

              def format_intention(intention)
                return nil unless intention

                {
                  intention_id: intention[:intention_id],
                  drive:        intention[:drive],
                  drive_label:  Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.drive_label(intention[:drive]),
                  domain:       intention[:domain],
                  goal:         intention[:goal],
                  salience:     intention[:salience].round(3),
                  state:        intention[:state],
                  age_ticks:    intention[:age_ticks]
                }
              end
            end
          end
        end
      end
    end
  end
end
