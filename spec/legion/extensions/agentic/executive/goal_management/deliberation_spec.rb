# frozen_string_literal: true

require 'legion/json'

RSpec.describe Legion::Extensions::Agentic::Executive::GoalManagement, '.deliberate' do
  def fact(id:, kind: :accepted, domain: :review, focus: :rollback, source: :human, **attrs)
    { id: id, kind: kind, domain: domain, focus: focus, source: source }.merge(attrs)
  end

  def consider(signals: [], **)
    described_class.deliberate(agent_id: 'one', identity: 'reader-a', generation: 1, signals: signals, **)
  end

  def saved(result:, **)
    Legion::JSON.load(Legion::JSON.dump(result.fetch(:snapshot)))
  end

  describe 'serializer-independent identity' do
    %i[generate pretty_generate].each do |encoding|
      it "retains #{encoding} identity and denials across a serializer change" do
        allow(Legion::JSON).to receive(:dump) { |value, **| Legion::JSON.public_send(encoding, value) }
        # Produce the actual historical pretty encoding before restoring with
        # the stable generator. No production snapshot is rewritten.
        allow(Legion::JSON).to receive(:generate) { |value| Legion::JSON.pretty_generate(value) } if encoding == :pretty_generate
        original = consider(signals: [fact(id: 'a'), fact(id: 'b'), fact(id: 'preference', kind: :preference, domain: :release),
                                      fact(id: 'withdraw', kind: :revoked, domain: :release),
                                      fact(id: 'veto', kind: :rejected, veto: true, domain: :deploy)])
        snapshot = saved(result: original)
        # Compaction may remove a closed row, but its withdrawal still applies.
        snapshot[:goals].reject! { |row| row[:domain] == 'release' }
        allow(Legion::JSON).to receive(:generate).and_call_original
        alternative = encoding == :generate ? :pretty_generate : :generate
        allow(Legion::JSON).to receive(:dump) { |value, **| Legion::JSON.public_send(alternative, value) }

        restored = consider(snapshot: snapshot)
        expect(restored[:snapshot]).to eq(snapshot)
        expect(restored[:selected][:id]).to eq(original[:selected][:id])
        incoming = [fact(id: 'c'), fact(id: 'renew-a', domain: :release), fact(id: 'renew-b', domain: :release),
                    fact(id: 'blocked-a', domain: :deploy), fact(id: 'blocked-b', domain: :deploy)]
        updated = consider(snapshot: saved(result: restored), signals: incoming)
        expect(updated[:selected]).to include(id: original[:selected][:id], evidence_ids: %w[a b c])
        expect(updated[:snapshot][:scope]).to eq(snapshot[:scope])
        expect(updated[:snapshot][:withdrawals]).to eq(snapshot[:withdrawals])
        expect(updated[:vetoes]).to eq(original[:vetoes])
        expect(updated[:goals].map { |row| row[:domain] }).to eq(['review'])
        expect(consider(snapshot: saved(result: updated), signals: incoming)[:changed]).to be(false)
        mixed = consider(snapshot: saved(result: updated), signals: [fact(id: 'new-question', kind: :question, focus: :audit)])
        expect(mixed[:goals].first[:id]).to eq(original[:selected][:id])
        expect(consider(snapshot: saved(result: mixed))[:snapshot]).to eq(mixed[:snapshot])
        invalid = saved(result: mixed)
        invalid[:goals].last[:id] = 'f' * 64
        expect { consider(snapshot: invalid) }.to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
        [{ agent_id: 'other' }, { identity: 'other' }, { generation: 2 }].each do |owner|
          expect { consider(snapshot: snapshot, **owner) }
            .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
        end
      end
    end

    it 'creates stable new identities regardless of dump formatting, including Unicode owners' do
      owner = { agent_id: 'agent-é', identity: 'reader/β', generation: 'project:one' }
      snapshots = %i[generate pretty_generate].map do |encoding|
        allow(Legion::JSON).to receive(:dump) { |value, **| Legion::JSON.public_send(encoding, value) }
        consider(**owner, signals: [fact(id: 'a'), fact(id: 'b')])[:snapshot]
      end
      expect(snapshots.first).to eq(snapshots.last)
      expect(consider(**owner, snapshot: snapshots.first)[:snapshot]).to eq(snapshots.first)
      expect { consider(**owner, snapshot: snapshots.first.merge(scope: 'f' * 64)) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
    end
  end

  describe 'goal settings' do
    include_context 'with Executive goal settings'

    it 're-ranks restored goals using the current priorities while preserving observations' do
      signals = [fact(id: 'a'), fact(id: 'b'), fact(id: 'c', kind: :question), fact(id: 'd', kind: :question)]
      prior = consider(signals: signals)
      expect(prior[:selected][:kind]).to eq('inquiry')
      policy.merge!(base_priority: { preparation: 0.7 }, support_boost: 0.06)
      next_review = consider(snapshot: saved(result: prior))
      expect(next_review[:selected]).to include(kind: 'preparation', evidence_ids: %w[a b], priority: 0.76)
      expect(consider(snapshot: saved(result: next_review))).to include(changed: false, selected: next_review[:selected])
    end

    it 'keeps old records readable when requiring more votes and honors standing preferences' do
      prior = consider(signals: [fact(id: 'a'), fact(id: 'b')])
      policy.merge!(min_support: 3, explicit_priority: 0.99)
      held = consider(snapshot: saved(result: prior))
      expect(held).to include(changed: true, selected: nil)
      renewed = consider(snapshot: saved(result: held), signals: [fact(id: 'c')])
      expect(renewed[:selected][:id]).to eq(prior[:selected][:id])
      explicit = consider(signals: [fact(id: 'setting', kind: :preference)])
      expect(explicit[:selected]).to include(explicit: true, priority: 0.99)
    end

    it 'accepts a withdrawal against the saved revision before applying stricter support settings' do
      prior = consider(signals: [fact(id: 'a'), fact(id: 'b')])
      goal = prior[:selected]
      policy[:min_support] = 4
      withdrawal = fact(id: 'stop', kind: :revoked, goal_id: goal[:id], revision: goal[:revision])
      result = consider(snapshot: saved(result: prior), signals: [withdrawal])
      expect(result[:goals].first).to include(reason: 'revoked', closed_by: 'stop')
    end

    it 'updates every affected domain in one review' do
      signals = %i[review incident].flat_map do |domain|
        [fact(id: "#{domain}-one", domain: domain), fact(id: "#{domain}-two", domain: domain)]
      end
      prior = consider(signals: signals)
      expect(prior[:goals].map { |goal| goal[:status] }).to eq(%w[active active])
      policy[:min_support] = 3
      held = consider(snapshot: saved(result: prior))
      expect(held[:goals].map { |goal| goal[:status] }).to eq(%w[blocked blocked])
      expect(consider(snapshot: saved(result: held))[:changed]).to be(false)
    end

    it 'limits new admissions without evicting existing open goals' do
      prior = consider(signals: [fact(id: 'a'), fact(id: 'b', kind: :question)])
      policy[:max_open] = 1
      extra = fact(id: 'other', kind: :friction, focus: :coverage)
      held = consider(snapshot: saved(result: prior), signals: [extra])
      expect(held[:goals]).to eq(prior[:goals])
      expect(held[:snapshot][:goals]).to eq(prior[:snapshot][:goals])
      policy[:max_open] = 3
      expect(consider(snapshot: saved(result: held), signals: [extra.merge(id: 'new')])[:goals].size).to eq(3)
    end

    it 'does not lose a standing preference replaced while the agenda exceeds a reduced limit' do
      prior = consider(signals: [fact(id: 'one', kind: :preference), fact(id: 'other', domain: :release)])
      policy[:max_open] = 1
      replacement = fact(id: 'two', kind: :preference, focus: :audit)
      changed = consider(snapshot: saved(result: prior), signals: [replacement])
      expect(changed[:selected]).to include(focus: 'audit', explicit: true)
      expect(changed[:goals]).to include(include(domain: 'release', evidence_ids: ['other']))
    end

    it 'limits evidence ranking and disclosure while retaining the anchor and all replay IDs' do
      observations = %w[a b c d e].map { |id| fact(id: id, kind: :friction) }
      prior = consider(signals: observations)
      policy[:max_evidence] = 2
      limited = consider(snapshot: saved(result: prior), signals: observations)
      expect(limited[:selected]).to include(priority: 0.69, evidence_ids: %w[a e])
      expect(limited).to include(snapshot: prior[:snapshot], changed: false)
      policy.clear
      expect(consider(snapshot: saved(result: limited))[:selected]).to eq(prior[:selected])
    end

    it 'limits visible closures without forgetting earlier withdrawals, stops or replay markers' do
      signals = %w[one two].flat_map do |name|
        [fact(id: name, domain: name, kind: :preference), fact(id: "stop-#{name}", domain: name, kind: :revoked)]
      end
      signals << fact(id: 'hold', focus: :deploy, kind: :rejected, veto: true)
      prior = consider(signals: signals)
      policy[:max_closed] = 1
      limited = consider(snapshot: saved(result: prior), signals: signals)
      expect(limited[:goals]).to contain_exactly(include(closed_by: 'stop-two'))
      expect(limited).to include(snapshot: prior[:snapshot], changed: false, vetoes: prior[:vetoes])
      attempts = %w[first second].flat_map do |id|
        [fact(id: id, domain: 'one'), fact(id: "again-#{id}", focus: :deploy)]
      end
      expect(consider(snapshot: saved(result: limited), signals: attempts)[:selected]).to be_nil
      policy.clear
      expect(consider(snapshot: saved(result: limited))[:goals]).to eq(prior[:goals])
    end
  end

  describe 'forming an agenda' do
    it 'keeps the owner and evidence out of inspection' do
      agenda = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliberation.new(
        agent_id: 'one', identity: 'reader-a', generation: 1, snapshot: nil, request_id: 'external'
      )
      agenda.review(signals: [fact(id: 'private-evidence')])
      expect(agenda.inspect).to eq('#<Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliberation>')
    end

    it 'waits for independent support rather than counting ticks or copied observations' do
      expect(consider).to include(changed: false, selected: nil, goals: [])
      before = consider(signals: [fact(id: 'turn1'), fact(id: 'turn1'), fact(id: 'copy', source: :assistant), fact(id: 'dream', source: :self)])
      expect(before[:selected]).to be_nil
      expect(before[:goals]).to contain_exactly(include(status: 'proposed', evidence_ids: ['turn1']))

      after = consider(signals: [fact(id: 'turn1')], snapshot: saved(result: before))
      expect(after).to eq(before.merge(changed: false))
      expect(consider(snapshot: saved(result: after))).to eq(after)
    end

    it 'uses the existing goal lifecycle and never touches cache, event listeners or dispatch' do
      expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence).not_to receive(:new)
      expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::FeedbackListener).not_to receive(:new)
      expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::TaskDispatcher).not_to receive(:new)
      expect(Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal).to receive(:from_h).and_call_original.at_least(:once)

      result = consider(signals: [fact(id: 'first', kind: :friction), fact(id: 'second', kind: :friction)])
      expect(result[:selected]).to include(status: 'active', kind: 'prevention', origin: 'self',
                                           domain: 'review', focus: 'rollback', next_action: 'isolate_cause',
                                           evidence_ids: %w[first second])
      expect(result.dig(:selected, :content)).to include('rollback')
      expect(result.dig(:selected, :benefit)).not_to be_empty
    end

    it 'chooses different checks for different partners on the next review after restoration' do
      short = [fact(id: 'one'), fact(id: 'two')]
      other = short.map { |event| event.merge(focus: :upgrade) }

      first = consider(signals: short)
      second = consider(signals: other, identity: 'reader-b')
      restored_a = consider(snapshot: saved(result: first), domain: :review)
      restored_b = consider(snapshot: saved(result: second), domain: :review, identity: 'reader-b')
      expect(restored_a[:selected]).to include(kind: 'preparation', focus: 'rollback', next_action: 'prepare_evidence')
      expect(restored_b[:selected]).to include(kind: 'preparation', focus: 'upgrade', next_action: 'prepare_evidence')
      expect(restored_a[:selected]).to eq(first[:selected])
      expect(restored_b[:selected]).to eq(second[:selected])

      copy = consider(signals: short, identity: 'reader-b')
      expect(copy[:selected][:id]).not_to eq(first[:selected][:id])
      expect(copy[:selected].except(:id)).to eq(first[:selected].except(:id))
      expect(consider(signals: other)[:selected][:focus]).to eq('upgrade')
    end

    it 'keeps open questions, prevents duplicate goals and separates domains' do
      signals = 3.times.map { |i| fact(id: i, kind: :question, domain: :debugging, focus: :symptom) }
      result = consider(signals: [*signals, fact(id: 'a'), fact(id: 'b')])
      expect(result[:goals].size).to eq(2)
      expect(result[:selected]).to include(kind: 'inquiry', next_action: 'investigate_question', evidence_ids: %w[0 1 2])
      expect(consider(domain: :review, snapshot: saved(result: result))[:selected]).to include(kind: 'preparation')
      expect(consider(domain: :unseen, snapshot: saved(result: result))[:selected]).to be_nil
    end

    it 'makes adoption, displacement and resumption conditional on actual support' do
      first = consider(signals: [fact(id: 'a'), fact(id: 'b')])
      pending = consider(signals: [fact(id: 'c', kind: :friction, focus: :rework)], snapshot: saved(result: first))
      expect(pending[:selected]).to eq(first[:selected])

      active = consider(signals: [fact(id: 'd', kind: :friction, focus: :rework)], snapshot: saved(result: pending))
      expect(active[:selected]).to include(kind: 'prevention')
      expect(active[:goals]).to include(include(id: first[:selected][:id], status: 'blocked'))
      done = consider(signals: [{ id: 'e', source: :human, kind: :resolved, goal_id: active[:selected][:id] }], snapshot: saved(result: active))
      expect(done[:goals]).to include(include(id: active[:selected][:id], status: 'completed', reason: 'resolved'))
      expect(done[:selected]).to include(id: first[:selected][:id], status: 'active')
      expect(done[:selected][:revision]).to be > first[:selected][:revision]
    end

    it 'abstains on conflicting evidence and revises the ranking with new support' do
      result = consider(signals: [fact(id: 'a'), fact(id: 'b'), fact(id: 'c', focus: :upgrade), fact(id: 'd', focus: :upgrade)])
      expect(result[:selected]).to be_nil
      expect(result[:goals].none? { |goal| goal[:status] == 'active' }).to be(true)
      revised = consider(signals: [fact(id: 'e', focus: :upgrade)], snapshot: saved(result: result))
      expect(revised[:selected]).to include(focus: 'upgrade', evidence_ids: %w[c d e])
    end

    it 'keeps adapting after both evidence lists fill up' do
      initial = consider(signals: 16.times.map { |i| fact(id: "old-#{i}") })
      shifted = consider(signals: 16.times.map { |i| fact(id: "new-#{i}", focus: :upgrade) }, snapshot: saved(result: initial))
      expect(shifted[:selected]).to include(focus: 'upgrade')
      expect(consider(snapshot: saved(result: shifted))[:selected]).to eq(shifted[:selected])
      expect(shifted[:goals].count { |goal| goal[:status] == 'active' }).to eq(1)
    end

    it 'respects a scoped learner abstention but never substitutes its ranking for evidence' do
      first = consider(signals: [fact(id: 'a')], preferred_focus: 'rollback')
      expect(first[:selected]).to be_nil
      undecided = consider(signals: [fact(id: 'b')], snapshot: saved(result: first), preferred_focus: nil)
      expect(consider(snapshot: saved(result: undecided))[:selected]).to be_nil
      selected = consider(signals: [fact(id: 'c')], snapshot: saved(result: undecided), preferred_focus: 'rollback')
      expect(selected[:selected]).to include(focus: 'rollback')
      held = consider(signals: [fact(id: 'd', focus: 'upgrade')], snapshot: saved(result: selected), preferred_focus: 'upgrade')
      expect(held[:selected]).to be_nil
      expect(consider(signals: [fact(id: 'e', focus: 'upgrade')], snapshot: saved(result: held), preferred_focus: 'upgrade')[:selected]).to include(focus: 'upgrade')
      expect { consider(signals: [fact(id: 'f'), fact(id: 'g')], preferred_focus: nil) }.to raise_error(ArgumentError)
    end
  end

  describe 'revision and withdrawal' do
    it 'never turns unmatched feedback into a veto on a later goal during replay' do
      signals = [fact(id: 'older', kind: :abandoned), fact(id: 'first'), fact(id: 'second')]
      initial = consider(signals: signals)
      expect(initial[:selected]).to include(focus: 'rollback')
      replayed = consider(signals: signals, snapshot: saved(result: initial))
      expect(replayed).to eq(initial.merge(changed: false))
    end

    it 'replaces conflicting standing preferences without treating them as new requests for work' do
      initial = consider(signals: [fact(id: 'a', kind: :preference, at: 100)])
      expect(initial[:selected]).to include(origin: 'self', explicit: true, focus: 'rollback')
      ignore = [fact(id: 'b', focus: :upgrade), fact(id: 'c', focus: :upgrade), fact(id: 'stale', focus: :upgrade, kind: :preference, at: 90)]
      expect(consider(signals: ignore, snapshot: saved(result: initial))[:selected]).to eq(initial[:selected])

      revised = consider(signals: [fact(id: 'd', kind: :preference, focus: :upgrade, at: 200)], snapshot: saved(result: initial))
      expect(revised[:selected]).to include(explicit: true, focus: 'upgrade')
      expect(revised[:goals]).to include(include(reason: 'superseded', status: 'abandoned', closed_by: 'd'))
      stale = consider(signals: [fact(id: 'e', kind: :preference, at: 180)], snapshot: saved(result: revised))
      expect(stale[:selected]).to eq(revised[:selected])
    end

    it 'revokes the whole matching preparation domain without removing other goals' do
      initial = consider(signals: [fact(id: 'a'), fact(id: 'b'), fact(id: 'c', focus: :upgrade),
                                   fact(id: 'x', kind: :preference, domain: :planning, focus: :risks)])
      revoke = { id: 'r', source: :human, kind: :revoked, domain: :review }
      result = consider(signals: [revoke], domain: :review, snapshot: saved(result: initial))
      expect(result[:selected]).to be_nil
      expect(result[:goals].count { |goal| goal[:reason] == 'revoked' }).to eq(2)
      expect(consider(domain: :planning, snapshot: saved(result: result))[:selected][:focus]).to eq('risks')

      after = consider(signals: [fact(id: 'd'), fact(id: 'e')], domain: :review, snapshot: saved(result: result))
      expect(after[:selected]).to be_nil
      renewed = consider(signals: [fact(id: 'f', kind: :preference)], domain: :review, snapshot: saved(result: after))
      expect(renewed[:selected]).to include(status: 'active', evidence_ids: ['f'])
      expect(renewed[:selected][:id]).not_to eq(initial[:goals].first[:id])
    end

    it 'can relearn an unhelpful approach only from independent new approvals' do
      initial = consider(signals: [fact(id: 'a'), fact(id: 'b')])
      result = consider(signals: [fact(id: 'c', kind: :rejected)], snapshot: saved(result: initial))
      expect(result).to include(selected: nil, vetoes: [])
      expect(result[:goals]).to contain_exactly(include(status: 'abandoned', reason: 'rejected'))
      one = consider(signals: [fact(id: 'a'), fact(id: 'b'), fact(id: 'd')], snapshot: saved(result: result))
      expect(one[:selected]).to be_nil
      earned = consider(signals: [fact(id: 'e')], snapshot: saved(result: one))
      expect(earned[:selected]).to include(status: 'active', evidence_ids: %w[d e])
      expect(earned[:selected][:id]).not_to eq(initial[:selected][:id])
    end

    it 'keeps explicit priority and unrelated inquiry goals on ordinary negative feedback' do
      first = consider(signals: [fact(id: 'a', kind: :preference), fact(id: 'b', kind: :question), fact(id: 'c', kind: :question)])
      reaction = fact(id: 'd', kind: :rejected, goal_id: first[:selected][:id])
      expect(consider(signals: [reaction], snapshot: saved(result: first))[:goals]).to eq(first[:goals])
      expect(consider(signals: [fact(id: 'e', kind: :rejected)], snapshot: saved(result: first))[:goals]).to eq(first[:goals])
    end

    it 'keeps withdrawal effective after compaction, even if a later scoring pass suggests the same choice' do
      cancelled = consider(signals: [fact(id: 'a'), fact(id: 'b'), fact(id: 'c', kind: :abandoned)])
      edits = 40.times.map { |i| fact(id: "pref#{i}", kind: :preference, domain: 'other', focus: "task#{i}") }
      later = consider(signals: edits, snapshot: saved(result: cancelled), domain: 'review')
      expect(later[:goals].none? { |goal| goal[:domain] == 'review' }).to be(true)
      revived = %w[d e].reduce(later) do |state, id|
        consider(signals: [fact(id: id)], preferred_focus: 'rollback', snapshot: saved(result: state), domain: :review)
      end
      expect(revived[:selected]).to be_nil
      explicit = consider(signals: [fact(id: 'again', kind: :preference)], snapshot: saved(result: revived), domain: :review)
      expect(explicit[:selected]).to include(focus: 'rollback', explicit: true, evidence_ids: ['again'])
    end

    it 'requires exact goal, focus, revision, timestamp and sender agreement for closure' do
      initial = consider(signals: [fact(id: 'a', at: 10), fact(id: 'b', at: 20)])
      goal = initial[:selected]
      exact = fact(id: 'close', kind: :resolved, at: 21, revision: goal[:revision], goal_id: goal[:id])
      variants = [{ identity: 'other' }, { domain: 'other' }, { goal_id: 'wrong' },
                  { focus: 'other' }, { at: 19 }, { revision: goal[:revision] - 1 }, { source: :verified }]
      variants.each do |variant|
        expect(consider(signals: [exact.merge(variant)], snapshot: saved(result: initial))[:selected]).to eq(goal)
      end
      expect(consider(signals: [exact], snapshot: saved(result: initial))[:selected]).to be_nil
    end

    it 'needs independent new evidence after disconfirmation and rejects a late receipt from the old goal' do
      initial = consider(signals: [fact(id: 'a', kind: :question), fact(id: 'b', kind: :question)])
      result = consider(signals: [fact(id: 'c', kind: :disconfirmed)], snapshot: saved(result: initial))
      expect(result[:selected]).to be_nil
      restarted = consider(signals: [fact(id: 'a', kind: :question), fact(id: 'd', kind: :question)], snapshot: saved(result: result))
      expect(restarted[:selected]).to be_nil
      reopened = consider(signals: [fact(id: 'e', kind: :question)], snapshot: saved(result: restarted))
      expect(reopened[:selected][:id]).not_to eq(initial[:selected][:id])
      late = fact(id: 'late', kind: :resolved, goal_id: initial[:selected][:id])
      expect(consider(signals: [late], snapshot: saved(result: reopened))[:selected]).to eq(reopened[:selected])
    end
  end

  describe 'standing focus vetoes' do
    let(:stop) { fact(id: 'stop', kind: :rejected, veto: true, scope: :standing) }
    let(:pair) { { domain: 'review', focus: 'rollback' } }

    it 'records a stop before a goal exists and prevents any inferred pursuit of that focus' do
      hold = consider(signals: [stop])
      expect(hold).to include(vetoes: [pair], goals: [], selected: nil)
      expect(consider(signals: [stop], snapshot: saved(result: hold))).to eq(hold.merge(changed: false))

      attempts = [
        fact(id: 'a'), fact(id: 'b'), fact(id: 'c', kind: :question), fact(id: 'd', kind: :question),
        fact(id: 'e', kind: :friction), fact(id: 'f', kind: :friction),
        fact(id: 'g', kind: :skill_gap, method: 'replay', source: :verified), fact(id: 'h', kind: :failure, method: 'replay', source: :verified)
      ]
      reconsidered = consider(signals: attempts, snapshot: saved(result: hold))
      expect(reconsidered).to include(vetoes: [pair], goals: [], selected: nil)
      expect(consider(signals: [fact(id: 'vote')], preferred_focus: 'rollback', snapshot: saved(result: reconsidered))[:selected]).to be_nil
    end

    it 'closes every existing pursuit of the focus, preserving another focus and another domain' do
      records = [
        fact(id: 'explicit', kind: :preference), fact(id: 'inquiry', kind: :question),
        fact(id: 'a', kind: :friction), fact(id: 'b', kind: :friction),
        fact(id: 'c', kind: :failure, source: :verified, method: 'replay'), fact(id: 'd', kind: :failure, source: :verified, method: 'replay'),
        fact(id: 'other1', kind: :question, focus: :upgrade), fact(id: 'other2', kind: :question, focus: :upgrade),
        fact(id: 'elsewhere', kind: :preference, domain: :planning)
      ]
      initial = consider(signals: records)
      expect(initial[:goals].size).to eq(6)
      stopped = consider(signals: [stop], snapshot: saved(result: initial), domain: :review)
      retired = stopped[:goals].select { |goal| goal.slice(:domain, :focus) == pair }
      expect(retired.map { |goal| goal[:kind] }).to contain_exactly('preparation', 'prevention', 'inquiry', 'skill_gap')
      expect(retired).to all(include(status: 'abandoned', reason: 'vetoed', closed_by: 'stop'))
      expect(stopped[:selected]).to include(domain: 'review', focus: 'upgrade')
      expect(consider(snapshot: saved(result: stopped), domain: :planning)[:selected]).to include(domain: 'planning', focus: 'rollback')
      expect(stopped[:vetoes]).to eq([pair])
    end

    it 'survives compaction and can only be lifted by a fresh standing preference for that exact pair' do
      stopped = consider(signals: [fact(id: 'first', kind: :preference, at: 1), stop.merge(at: 2)])
      snapshot = saved(result: stopped)
      2.times do |batch|
        churn = 160.times.map do |i|
          fact(id: "unrelated-#{batch}-#{i}", domain: 'elsewhere', kind: :preference, focus: "topic#{i}")
        end
        snapshot = saved(result: consider(signals: churn, snapshot: snapshot))
      end
      expect(snapshot[:recent_ids]).not_to include('stop')
      expect(snapshot[:goals].none? { |goal| goal[:domain] == 'review' }).to be(true)
      expect(consider(signals: [stop], snapshot: snapshot)[:changed]).to be(false)

      unrelated = [fact(id: 'other-domain', kind: :preference, domain: :planning, at: 3),
                   fact(id: 'other-focus', kind: :preference, focus: :upgrade, at: 3),
                   fact(id: 'one-time', kind: :preference, scope: :turn, at: 4),
                   fact(id: 'stale', kind: :preference, at: 1), fact(id: 'ambiguous', kind: :preference, at: 2),
                   fact(id: 'x', kind: :friction), fact(id: 'y', kind: :friction)]
      held = consider(signals: unrelated, snapshot: snapshot)
      expect(held[:vetoes]).to eq([pair])
      expect(held[:goals].none? { |goal| goal.slice(:domain, :focus) == pair }).to be(true)
      resume = fact(id: 'resume', kind: :preference, scope: 'standing', at: 5)
      renewed = consider(signals: [resume], snapshot: saved(result: held), domain: :review)
      expect(renewed[:vetoes]).to be_empty
      expect(renewed[:selected]).to include(pair.merge(explicit: true, evidence_ids: ['resume']))
      expect(consider(signals: [stop.merge(at: 2), resume], snapshot: saved(result: renewed), domain: :review)).to eq(renewed.merge(changed: false))
      delayed = consider(signals: [stop.merge(id: 'delayed', at: 3)], snapshot: saved(result: renewed), domain: :review)
      expect(delayed[:vetoes]).to be_empty
      expect(delayed[:selected]).to eq(renewed[:selected])
      expect(consider(signals: [stop.merge(id: 'fresh', at: 6)], snapshot: saved(result: renewed))[:vetoes]).to eq([pair])
    end

    it 'rejects untrusted, one-turn, malformed and unscoped stop instructions' do
      invalid = [{ source: :verified }, { temporary: true }, { scope: :turn }, { domain: nil },
                 { identity: 'other' }, { generated: true }, { quoted: true }, { focus: nil }, { veto: 'true' }]
      expect(consider(signals: invalid.map { |changes| stop.merge(changes) })).to eq(consider)
      result = consider(signals: [stop.merge(scope: :project)])
      expect(result[:vetoes]).to eq([pair])
      expect(consider(generation: 2)[:vetoes]).to be_empty
      expect(consider(agent_id: 'other')[:vetoes]).to be_empty
      expect(consider(identity: 'other')[:vetoes]).to be_empty
      expect { consider(snapshot: saved(result: result), identity: 'other') }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
    end

    it 'distinguishes a subsequent vote from a newer explicit preference when a stop arrives late' do
      prior = consider(signals: [fact(id: 'preference', at: 10, kind: :preference), fact(id: 'helpful', at: 30)])
      expect(consider(signals: [stop.merge(at: 20)], snapshot: saved(result: prior))[:vetoes]).to eq([pair])
      expect(consider(signals: [stop.merge(at: 5)], snapshot: saved(result: prior))[:vetoes]).to be_empty
    end

    it 'holds separate denials for other domains and foci when one is lifted' do
      stops = [stop, stop.merge(id: 'other-focus', focus: 'upgrade'), stop.merge(id: 'other-domain', domain: 'planning')]
      result = consider(signals: stops)
      expect(result[:vetoes].size).to eq(3)
      restored = saved(result: result)
      restored[:vetoes] = restored.fetch(:vetoes).map { |entry| entry.transform_keys(&:to_s) }
      restored = restored.transform_keys(&:to_s)
      reset = consider(signals: [fact(id: 'renew', kind: :preference)], snapshot: restored)
      expect(reset[:vetoes]).to contain_exactly(pair.merge(focus: 'upgrade'), pair.merge(domain: 'planning'))
      expect(reset[:selected]).to include(pair)
      expect(consider(snapshot: saved(result: reset))[:vetoes]).to eq(reset[:vetoes])
    end

    it 'never drops a live veto to make space' do
      stops = 256.times.map { |i| stop.merge(id: "stop#{i}", focus: "topic#{i}") }
      full = consider(signals: stops)
      expect { consider(signals: [stop], snapshot: saved(result: full)) }.to raise_error(RangeError)

      released = consider(signals: [fact(id: 'renew', kind: :preference, focus: 'topic3')], snapshot: saved(result: full))
      updated = consider(signals: [stop], snapshot: saved(result: released))
      expect(updated[:vetoes].size).to eq(256)
      expect(updated[:vetoes]).to include(pair, pair.merge(focus: 'topic0'))
      expect(updated[:vetoes]).not_to include(pair.merge(focus: 'topic3'))
    end

    it 'rejects corrupted states and keeps reading old snapshots that predate vetoes' do
      live = consider(signals: [fact(id: 'p', kind: :preference)])
      held = saved(result: consider(signals: [stop]))
      expect { consider(snapshot: held.merge(vetoes: held[:vetoes] * 2)) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      expect { consider(snapshot: held.merge(vetoes: [pair])) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      expect { consider(snapshot: held.merge(goals: live[:snapshot][:goals])) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      expect(consider(snapshot: saved(result: live).except(:vetoes))[:selected]).to eq(live[:selected])
    end
  end

  describe 'technique evidence' do
    it 'separates skill reliability from personal approval' do
      failures = %w[x y].map { |id| fact(id: id, kind: :failure, source: :verified, method: 'fixture_replay') }
      initial = consider(signals: [fact(id: 'a'), fact(id: 'b'), *failures, failures.last.merge(kind: 'skill_gap')])
      expect(initial[:selected]).to include(kind: 'skill_gap', next_action: 'practice_method', method: 'fixture_replay', evidence_ids: %w[x y])
      success = fact(id: 'z', kind: :success, source: :verified, method: :fixture_replay)

      wrong = consider(signals: [success.merge(method: :schema_diff), success.merge(source: :human)], snapshot: saved(result: initial))
      expect(wrong[:selected]).to eq(initial[:selected])
      revised = consider(signals: [success], snapshot: saved(result: initial))
      expect(revised[:goals]).to include(include(status: 'completed', reason: 'success', closed_by: 'z', kind: 'skill_gap'))
      expect(revised[:selected]).to include(status: 'active', kind: 'preparation', evidence_ids: %w[a b])
    end

    it 'does not combine failures from unrelated methods and discounts a recovered attempt' do
      first = fact(id: 'a', kind: :skill_gap, source: :verified, method: :replay)
      second = fact(id: 'b', kind: :skill_gap, source: :verified, method: :diff)
      initial = consider(signals: [first, second])
      expect(initial[:selected]).to be_nil
      recovered = consider(signals: [first.merge(kind: :success, id: 'c'), first.merge(id: 'd')], snapshot: saved(result: initial))
      expect(recovered[:selected]).to be_nil
      expect(consider(signals: [first.merge(id: 'e')], snapshot: saved(result: recovered))[:selected]).to include(method: 'replay', evidence_ids: %w[d e])
    end
  end

  describe 'private, bounded snapshots' do
    it 'refuses mismatched snapshots, including other instances of the same human' do
      snapshot = saved(result: consider(signals: [fact(id: 'a'), fact(id: 'b')]))
      [{ agent_id: 'two' }, { identity: 'reader-b' }, { generation: 2 }, { identity: '' }, { agent_id: nil }].each do |changes|
        expect { consider(snapshot: snapshot, **changes) }.to raise_error(ArgumentError)
      end
      expect(consider(identity: 'reader-b')[:goals]).to be_empty
      expect(consider(agent_id: 'two')[:goals]).to be_empty
    end

    it 'distinguishes invalid owner arguments from invalid stored state' do
      expect { consider(identity: nil) }.to raise_error(ArgumentError) do |error|
        expect(error).to be_instance_of(ArgumentError)
      end
    end

    it 'rejects malformed snapshots and does not rehydrate arbitrary content' do
      snapshot = saved(result: consider(signals: [fact(id: 'a'), fact(id: 'b')]))
      record = snapshot[:goals].first
      ambiguous = snapshot.merge('scope' => snapshot[:scope])
      expect { consider(snapshot: ambiguous) }.to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      [{ id: 'other' }, { 'id' => record[:id] }, { status: 'nonsense' }, { evidence_ids: %w[a a] }, { revision: 0 }, { domain: 'other' }].each do |changes|
        expect { consider(snapshot: snapshot.merge(goals: [record.merge(changes)])) }
          .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      end
      expect { consider(snapshot: snapshot.merge(goals: [record, record])) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      expect { consider(snapshot: snapshot.merge(version: 999)) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      expect { consider(snapshot: []) }
        .to raise_error(Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot)
      overridden = snapshot.merge(goals: [record.merge(content: 'unsafe', runner_mapping: { operation: 'unsafe' })])
      expect(Legion::JSON.dump(consider(snapshot: overridden))).not_to include('unsafe')
    end

    it 'ignores mismatched scope, unknown sources, goal outputs and unvalidated labels' do
      invalid = [
        nil, {}, fact(id: 'a', source: :self), fact(id: 'b', source: :imported), fact(id: 'c', source: :system),
        fact(id: 'd', identity: 'other'), fact(id: 'e', agent_id: 'two'), fact(id: 'f', generation: 2),
        fact(id: 'g', kind: :preference, focus: 'do something'), fact(id: 'h', domain: 'x' * 65),
        fact(id: 'i', at: Float::NAN), fact(id: 'j', source: :verified, kind: :accepted),
        fact(id: 'k', origin: 'self'), fact(id: 'l', replayed: true), fact(id: 'm', internal: true), fact(id: 'n', focus: false),
        fact(id: 'o', focus: "\xff".b), fact(id: 'p', kind: :preference).merge('source' => 'human')
      ]
      expect(consider(signals: invalid)).to eq(consider)
      input = fact(id: 'k', kind: :preference, content: 'sensitive sample')
      result = consider(signals: [input])
      expect(Legion::JSON.dump(result)).not_to include('sensitive sample', 'reader-a')
      expect(consider(signals: result[:goals], snapshot: saved(result: result))).to eq(result.merge(changed: false))
    end

    it 'preserves provenance checks for legacy string keys and refuses conflicting forms' do
      invalid = %i[quoted forwarded internal generated replayed document incognito].map do |flag|
        fact(id: flag, kind: :preference).merge(flag => true).transform_keys(&:to_s)
      end
      invalid << fact(id: 'owner', kind: :preference, agent_id: 'other').transform_keys(&:to_s)
      invalid << fact(id: 'duplicate', kind: :preference).merge('kind' => 'accepted')
      expect(consider(signals: invalid)).to eq(consider)
    end

    it 'takes ownership of accepted fields before returning the private snapshot' do
      focus = +'rollback'
      event = +'turn1'
      saved_input = consider(signals: [fact(id: event, kind: :preference, focus: focus)])
      focus.replace('upgrade')
      event.replace('turn2')
      expect(consider(snapshot: saved(result: saved_input))[:selected]).to include(focus: 'rollback', evidence_ids: ['turn1'])
    end

    it 'never mutates input histories and accepts serialized key forms' do
      snapshot = saved(result: consider(signals: [fact(id: 'a')]))
      previous = Legion::JSON.dump(snapshot)
      now = consider(signals: [fact(id: 'b').transform_keys(&:to_s)], snapshot: snapshot)
      expect(Legion::JSON.dump(snapshot)).to eq(previous)
      restored = saved(result: now)
      restored[:goals] = restored.fetch(:goals).map { |entry| entry.transform_keys(&:to_s) }
      restored = restored.transform_keys(&:to_s)
      expect(consider(snapshot: restored)[:selected]).to eq(now[:selected])
    end

    it 'caps the working set and preserves the original commitment under a flood of novelty' do
      initial = consider(signals: [fact(id: 'a'), fact(id: 'b')])
      stream = 100.times.map { |i| fact(id: "new-#{i}", focus: "topic#{i}", kind: :question) }
      result = consider(signals: stream, snapshot: saved(result: initial))
      expect(result[:selected]).to eq(initial[:selected])
      expect(result[:goals].size).to be <= 16
      expect { consider(signals: Array.new(257) { fact(id: 'overflow') }) }.to raise_error(ArgumentError)
    end

    it 'retains the first anchor, caps repeat evidence and compacts terminal history across restarts' do
      event = fact(id: 'a', kind: :preference)
      first = consider(signals: [event])
      repeated = consider(signals: 100.times.map { |i| fact(id: "id-#{i}") }, snapshot: saved(result: first))
      expect(repeated[:selected][:id]).to eq(first[:selected][:id])
      expect(repeated[:selected][:evidence_ids].first).to eq('a')
      expect(repeated[:selected][:evidence_ids].length).to eq(8)
      closed = 200.times.map { |i| event.merge(id: "replacement-#{i}", focus: "topic#{i}") }
      latest = consider(signals: closed, snapshot: saved(result: repeated))
      expect(latest[:goals].size).to eq(17)
      expect(latest[:snapshot][:recent_ids].size).to eq(256)
      expect(consider(snapshot: saved(result: latest))[:selected]).to eq(latest[:selected])
    end
  end
end
