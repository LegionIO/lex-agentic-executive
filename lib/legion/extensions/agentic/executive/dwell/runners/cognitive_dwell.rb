# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Dwell
          module Runners
            module CognitiveDwell
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def add_topic(content:, topic_type: :concept, salience: 0.5,
                            novelty: 0.5, emotional_intensity: 0.3, complexity: 0.5, engine: nil, **)
                eng = engine || default_engine
                topic = eng.add_topic(content: content, topic_type: topic_type, salience: salience,
                                      novelty: novelty, emotional_intensity: emotional_intensity,
                                      complexity: complexity)
                log.debug { '[dwell] action=add_topic status=added' }
                { success: true, topic: topic.to_h }
              end

              def focus_on(topic_id:, engine: nil, **)
                eng = engine || default_engine
                topic = eng.focus_on(topic_id: topic_id)
                log.debug { "[dwell] action=focus_on found=#{!topic.nil?}" }
                return { success: false, error: 'topic not found' } unless topic

                { success: true, topic: topic.to_h }
              end

              def disengage(topic_id:, force: 0.0, engine: nil, **)
                eng = engine || default_engine
                topic = eng.disengage(topic_id: topic_id, force: force)
                log.debug { "[dwell] action=disengage found=#{!topic.nil?}" }
                return { success: false, error: 'topic not found' } unless topic

                { success: true, topic: topic.to_h }
              end

              def decay(engine: nil, **)
                eng = engine || default_engine
                result = eng.decay_all!
                log.debug { "[dwell] action=decay topics=#{result[:topics_decayed]}" } if result[:topics_decayed].positive?
                { success: true, **result }
              end

              def current_topic(engine: nil, **)
                eng = engine || default_engine
                topic = eng.current_topic
                log.debug { "[dwell] action=current_topic found=#{!topic.nil?}" }
                return { success: false, error: 'no current topic' } unless topic

                { success: true, topic: topic.to_h }
              end

              def sticky_topics(engine: nil, **)
                eng = engine || default_engine
                topics = eng.sticky_topics
                log.debug { "[dwell] action=sticky_topics count=#{topics.size}" }
                { success: true, topics: topics.map(&:to_h) }
              end

              def ruminating_topics(engine: nil, **)
                eng = engine || default_engine
                topics = eng.ruminating_topics
                log.debug { "[dwell] action=ruminating_topics count=#{topics.size}" }
                { success: true, topics: topics.map(&:to_h) }
              end

              def most_engaging(limit: 5, engine: nil, **)
                eng = engine || default_engine
                topics = eng.most_engaging(limit: limit)
                log.debug { "[dwell] action=most_engaging count=#{topics.size}" }
                { success: true, topics: topics.map(&:to_h) }
              end

              def dwell_report(engine: nil, **)
                eng = engine || default_engine
                report = eng.dwell_report
                log.debug { "[dwell] action=dwell_report topics=#{report[:total_topics]} sticky=#{report[:sticky_count]}" }
                { success: true, report: report }
              end

              def status(engine: nil, **)
                eng = engine || default_engine
                stats = eng.to_h
                log.debug { "[dwell] action=status topics=#{stats[:total_topics]} focused=#{!stats[:current_topic_id].nil?}" }
                { success: true, **stats }
              end

              private

              def default_engine
                @default_engine ||= Legion::Extensions::Agentic::Executive::Dwell::Helpers::DwellEngine.new
              end
            end
          end
        end
      end
    end
  end
end
