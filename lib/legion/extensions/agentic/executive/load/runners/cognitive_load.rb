# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/load/helpers/constants'
require 'legion/extensions/agentic/executive/load/helpers/load_model'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Load
          module Runners
            # Local callable operations for intrinsic, extraneous and germane cognitive load.
            module CognitiveLoad
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::Load::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def report_intrinsic(amount:, source: :unknown, **)
                model = load_model
                model.add_intrinsic(amount: amount, source: source)
                log.debug { "[load] action=report_intrinsic ratio=#{model.load_ratio.round(2)} label=#{model.load_label}" }
                { success: true, load_type: :intrinsic, amount: amount, source: source, current_state: model.to_h }
              end

              def report_extraneous(amount:, source: :unknown, **)
                model = load_model
                model.add_extraneous(amount: amount, source: source)
                log.debug { "[load] action=report_extraneous ratio=#{model.load_ratio.round(2)} label=#{model.load_label}" }
                { success: true, load_type: :extraneous, amount: amount, source: source, current_state: model.to_h }
              end

              def report_germane(amount:, source: :unknown, **)
                model = load_model
                model.add_germane(amount: amount, source: source)
                log.debug { "[load] action=report_germane ratio=#{model.load_ratio.round(2)} label=#{model.load_label}" }
                { success: true, load_type: :germane, amount: amount, source: source, current_state: model.to_h }
              end

              def reduce_overhead(amount:, **)
                model = load_model
                before = model.extraneous
                model.reduce_extraneous(amount: amount)
                after = model.extraneous
                log.debug { "[load] action=reduce_overhead delta=#{(before - after).round(2)}" }
                { success: true, before: before.round(4), after: after.round(4), delta: (before - after).round(4), current_state: model.to_h }
              end

              def update_cognitive_load(**)
                model = load_model
                model.decay
                snapshot = model.to_h
                log.debug { "[load] action=update_cognitive_load ratio=#{snapshot[:load_ratio]} label=#{snapshot[:load_label]}" } if snapshot[:load_ratio].positive?
                { success: true, action: :decay, current_state: snapshot }
              end

              def adjust_capacity(new_capacity:, **)
                model = load_model
                before = model.capacity
                model.adjust_capacity(new_capacity: new_capacity)
                after = model.capacity
                log.debug { "[load] action=adjust_capacity before=#{before.round(2)} after=#{after.round(2)}" }
                { success: true, before: before.round(4), after: after.round(4), current_state: model.to_h }
              end

              def load_status(**)
                model = load_model
                status = model.to_h
                log.debug { "[load] action=load_status overloaded=#{status[:overloaded]} underloaded=#{status[:underloaded]}" }
                { success: true, status: status }
              end

              def load_recommendation(**)
                model = load_model
                rec = model.recommendation
                log.debug { "[load] action=load_recommendation label=#{model.load_label}" }
                {
                  success:        true,
                  recommendation: rec,
                  load_label:     model.load_label,
                  load_ratio:     model.load_ratio.round(4),
                  germane_ratio:  model.germane_ratio.round(4),
                  overloaded:     model.overloaded?,
                  underloaded:    model.underloaded?
                }
              end

              def cognitive_load_stats(**)
                model = load_model
                history = model.load_history

                stats = load_model.compute_history_stats(history)
                log.debug { "[load] action=cognitive_load_stats history_size=#{history.size} avg_ratio=#{stats[:avg_load_ratio]}" }
                { success: true, history_size: history.size, stats: stats, current_state: model.to_h }
              end
            end
          end
        end
      end
    end
  end
end
