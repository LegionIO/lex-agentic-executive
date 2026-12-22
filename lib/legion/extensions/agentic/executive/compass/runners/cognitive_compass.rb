# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Compass
          module Runners
            module CognitiveCompass
              include Legion::Logging::Helper
              extend self

              def take_bearing(direction:, context:, confidence: nil, engine: nil, **)
                eng     = resolve_engine(engine)
                bearing = eng.take_bearing(direction: direction, context: context,
                                           confidence: confidence)
                log.debug { '[compass] action=take_bearing status=recorded' }
                { success: true, bearing: bearing.to_h }
              rescue ArgumentError => e
                handle_exception(e.exception('invalid bearing'), level: :warn, operation: :take_bearing)
                { success: false, error: e.message }
              end

              def register_bias(bias_type:, domain:, declination: nil,
                                strength: nil, engine: nil, **)
                eng  = resolve_engine(engine)
                bias = eng.register_bias(bias_type: bias_type, domain: domain,
                                         declination: declination, strength: strength)
                log.debug { '[compass] action=register_bias status=registered' }
                { success: true, bias: bias.to_h }
              rescue ArgumentError => e
                handle_exception(e.exception('bias registration refused'), level: :warn, operation: :register_bias)
                { success: false, error: e.message }
              end

              def calibrate(bias_id:, amount: nil, engine: nil, **)
                eng  = resolve_engine(engine)
                opts = { bias_id: bias_id }
                opts[:amount] = amount if amount
                bias = eng.calibrate(**opts)
                log.info '[compass] action=calibrate status=calibrated'
                { success: true, bias: bias.to_h }
              rescue ArgumentError => e
                handle_exception(e.exception('bias calibration refused'), level: :warn, operation: :calibrate)
                { success: false, error: e.message }
              end

              def list_bearings(engine: nil, direction: nil, **)
                eng     = resolve_engine(engine)
                results = eng.all_bearings
                results = results.select { |b| b.direction == direction.to_sym } if direction
                log.debug { "[compass] action=list_bearings count=#{results.size}" }
                { success: true, bearings: results.map(&:to_h), count: results.size }
              end

              def list_biases(engine: nil, **)
                eng = resolve_engine(engine)
                biases = eng.all_biases
                log.debug { "[compass] action=list_biases count=#{biases.size}" }
                { success: true, biases: biases.map(&:to_h), count: biases.size }
              end

              def compass_status(engine: nil, **)
                eng = resolve_engine(engine)
                report = eng.compass_report
                log.debug { "[compass] action=compass_status bearings=#{report[:total_bearings]} biases=#{report[:total_biases]}" }
                { success: true, report: report }
              end

              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              private

              def resolve_engine(engine)
                engine || default_engine
              end

              def default_engine
                @default_engine ||= Helpers::CompassEngine.new
              end
            end
          end
        end
      end
    end
  end
end
