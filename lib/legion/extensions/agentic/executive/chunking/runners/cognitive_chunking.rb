# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Chunking
          module Runners
            module CognitiveChunking
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def add_item(content:, domain: :general, engine: nil, **)
                eng = engine || chunking_engine
                result = eng.add_item(content: content, domain: domain)
                log.debug { "[chunking] action=add_item success=#{result[:success]}" }
                result
              end

              def create_chunk(label:, item_ids:, engine: nil, **)
                eng = engine || chunking_engine
                result = eng.create_chunk(label: label, item_ids: item_ids)
                log.debug { "[chunking] action=create_chunk items=#{item_ids.size} success=#{result[:success]}" }
                result
              end

              def merge_chunks(chunk_ids:, label:, engine: nil, **)
                eng = engine || chunking_engine
                result = eng.merge_chunks(chunk_ids: chunk_ids, label: label)
                log.debug { "[chunking] action=merge_chunks sources=#{chunk_ids.size} success=#{result[:success]}" }
                result
              end

              def load_to_working_memory(chunk_id:, engine: nil, **)
                eng = engine || chunking_engine
                result = eng.load_to_working_memory(chunk_id: chunk_id)
                log.debug { "[chunking] action=load_to_working_memory size=#{result[:working_memory_size]} success=#{result[:success]}" }
                result
              end

              def unload_from_working_memory(chunk_id:, engine: nil, **)
                eng = engine || chunking_engine
                result = eng.unload_from_working_memory(chunk_id: chunk_id)
                log.debug { "[chunking] action=unload_from_working_memory success=#{result[:success]}" }
                result
              end

              def working_memory_status(engine: nil, **)
                eng    = engine || chunking_engine
                load   = eng.working_memory_load
                label  = Legion::Extensions::Agentic::Executive::Chunking::Helpers::Constants::CAPACITY_LABELS.find { |range, _| range.cover?(load) }&.last || :empty

                log.debug { "[chunking] action=working_memory_status load=#{load.round(2)} label=#{label}" }
                {
                  success:    true,
                  size:       eng.working_memory.size,
                  capacity:   Legion::Extensions::Agentic::Executive::Chunking::Helpers::Constants::WORKING_MEMORY_CAPACITY,
                  load:       load,
                  label:      label,
                  overloaded: eng.working_memory_overloaded?
                }
              end

              def decay_all(engine: nil, **)
                eng    = engine || chunking_engine
                result = eng.decay_all!
                log.debug { "[chunking] action=decay_all chunks_decayed=#{result[:chunks_decayed]}" } if result[:chunks_decayed].positive?
                result
              end

              def reinforce_chunk(chunk_id:, engine: nil, **)
                eng    = engine || chunking_engine
                result = eng.reinforce_chunk(chunk_id: chunk_id)
                log.debug { "[chunking] action=reinforce_chunk success=#{result[:success]}" }
                result
              end

              def chunking_report(engine: nil, **)
                eng    = engine || chunking_engine
                report = eng.chunking_report
                log.debug do
                  "[chunking] action=report items=#{report[:total_items]} chunks=#{report[:total_chunks]} efficiency=#{report[:chunking_efficiency].round(2)}"
                end
                { success: true, report: report }
              end

              def strongest_chunks(limit: 10, engine: nil, **)
                eng    = engine || chunking_engine
                chunks = eng.strongest_chunks(limit: limit)
                log.debug { "[chunking] action=strongest_chunks count=#{chunks.size}" }
                { success: true, chunks: chunks }
              end

              def unchunked_items(engine: nil, **)
                eng   = engine || chunking_engine
                items = eng.unchunked_items
                log.debug { "[chunking] action=unchunked_items count=#{items.size}" }
                { success: true, items: items }
              end

              private

              def chunking_engine
                @chunking_engine ||= Legion::Extensions::Agentic::Executive::Chunking::Helpers::ChunkingEngine.new
              end
            end
          end
        end
      end
    end
  end
end
