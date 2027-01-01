# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable-next RSpec/MultipleMemoizedHelpers
RSpec.describe DnsMadeEasy::Zone::ApplyExecutor do
  describe '#call' do
    subject(:result) do
      described_class.new(
        client: client,
        domain: domain,
        plan: plan,
        remote_records: remote_records,
        mode: mode,
        spinner_factory: spinner_factory,
        sleeper: sleeper
      ).call
    end

    let(:sleep_calls) { [] }
    let(:sleeper) { ->(seconds) { sleep_calls << seconds } }

    let(:domain) { 'example.com' }
    let(:client) { instance_double(DnsMadeEasy::Api::Client) }
    let(:spinner_factory) { ->(_) { spinner_group } }
    let(:spinner_group) { fake_spinner_group_class.new }
    let(:fake_spinner_group_class) do
      Class.new do
        def initialize
          @jobs = []
        end

        def register(*, &block)
          @jobs << block
        end

        def auto_spin
          @jobs.each { |job| job.call(fake_spinner) }
        end

        private

        def fake_spinner
          @fake_spinner ||= Class.new do
            def success; end

            def error; end
          end.new
        end
      end
    end
    let(:mode) { :merge }
    let(:apex_a) { DnsMadeEasy::Zone::Record.new(owner: '@', type: 'A', value: '203.0.113.10', ttl: 300) }
    let(:www_cname) { DnsMadeEasy::Zone::Record.new(owner: 'www', type: 'CNAME', value: '@', ttl: 300) }
    let(:old_www_a) { DnsMadeEasy::Zone::Record.new(owner: 'www', type: 'A', value: '203.0.113.20', ttl: 300) }
    let(:new_www_a) { DnsMadeEasy::Zone::Record.new(owner: 'www', type: 'A', value: '203.0.113.21', ttl: 300) }
    let(:apex_ns) { DnsMadeEasy::Zone::Record.new(owner: '@', type: 'NS', value: 'ns1.dnsmadeeasy.com.', ttl: 300) }
    let(:delegated_ns) { DnsMadeEasy::Zone::Record.new(owner: 'delegated', type: 'NS', value: 'ns1.example.net.', ttl: 300) }
    let(:create_action) { DnsMadeEasy::Zone::PlanAction.new(action: 'create', record: www_cname) }
    let(:update_action) do
      DnsMadeEasy::Zone::PlanAction.new(action: 'update', remote_record: old_www_a, desired_record: new_www_a)
    end
    let(:apex_ns_delete_action) { DnsMadeEasy::Zone::PlanAction.new(action: 'skipped_delete', record: apex_ns) }
    let(:delegated_ns_delete_action) { DnsMadeEasy::Zone::PlanAction.new(action: 'skipped_delete', record: delegated_ns) }
    let(:plan) do
      DnsMadeEasy::Zone::Plan.new(
        creates: [create_action],
        updates: [update_action],
        skipped_deletes: [apex_ns_delete_action, delegated_ns_delete_action]
      )
    end
    let(:remote_records) do
      DnsMadeEasy::Zone::RemoteRecords.new(
        provider_records: [
          DnsMadeEasy::Zone::ProviderRecord.new(record: old_www_a, provider_id: 20),
          DnsMadeEasy::Zone::ProviderRecord.new(record: apex_ns, provider_id: 30),
          DnsMadeEasy::Zone::ProviderRecord.new(record: delegated_ns, provider_id: 40)
        ]
      )
    end

    before do
      allow(client).to receive(:create_record)
      allow(client).to receive(:update_record)
      allow(client).to receive(:delete_record)
    end

    context 'with merge mode' do
      it { is_expected.to be_success }

      it 'creates missing records' do
        expect(client).to receive(:create_record).with(domain, 'www', 'CNAME', '@', hash_including('ttl' => 300))

        result
      end

      it 'updates changed records' do
        expect(client).to receive(:update_record).with(
          domain,
          20,
          'www',
          'A',
          '203.0.113.21',
          hash_including('ttl' => 300)
        )

        result
      end

      it 'does not delete records' do
        expect(client).not_to receive(:delete_record)

        result
      end

      describe 'apply result' do
        subject(:apply_result) { result.value! }

        its(:applied_actions) { is_expected.to contain_exactly(create_action, update_action) }
        its(:skipped_actions) { is_expected.to contain_exactly(apex_ns_delete_action, delegated_ns_delete_action) }
        its(:failed_actions) { is_expected.to be_empty }
      end
    end

    # As when the API returns both "mail" and "mail.example.com." as targets.
    context 'when two remote records are equal' do
      let(:remote_mx) do
        Array.new(2) { DnsMadeEasy::Zone::Record.new(owner: '@', type: 'MX', value: 'mail.example.com.', priority: 10) }
      end
      let(:desired_mx) do
        %w[mx1.example.net. mx2.example.net.].map { |value| remote_mx.first.new(value: value) }
      end
      let(:plan) { DnsMadeEasy::Zone::Diff.new(desired_records: desired_mx, remote_records: remote_mx).call }
      let(:remote_records) do
        DnsMadeEasy::Zone::RemoteRecords.new(
          provider_records: remote_mx.zip([101, 102]).map do |record, id|
            DnsMadeEasy::Zone::ProviderRecord.new(record: record, provider_id: id)
          end
        )
      end

      it 'updates each record under its own id' do
        expect(client).to receive(:update_record).with(domain, 101, '', 'MX', 'mx1.example.net.', anything)
        expect(client).to receive(:update_record).with(domain, 102, '', 'MX', 'mx2.example.net.', anything)

        result
      end
    end

    context 'with TXT records' do
      let(:short_txt) { DnsMadeEasy::Zone::Record.new(owner: 'spf', type: 'TXT', value: 'v=spf1 ~all') }
      let(:long_txt) { DnsMadeEasy::Zone::Record.new(owner: 'dkim', type: 'TXT', value: 'k' * 300) }
      let(:plan) do
        DnsMadeEasy::Zone::Plan.new(
          creates: [short_txt, long_txt].map { |record| DnsMadeEasy::Zone::PlanAction.new(action: 'create', record: record) }
        )
      end

      it 'quotes only the value that the API has to split' do
        expect(client).to receive(:create_record).with(domain, 'spf', 'TXT', 'v=spf1 ~all', anything)
        expect(client).to receive(:create_record).with(domain, 'dkim', 'TXT', %("#{'k' * 300}"), anything)

        result
      end
    end

    context 'with add-only mode' do
      let(:mode) { :add_only }

      it 'creates missing records' do
        expect(client).to receive(:create_record).with(domain, 'www', 'CNAME', '@', hash_including('ttl' => 300))

        result
      end

      it 'does not update records' do
        expect(client).not_to receive(:update_record)

        result
      end

      it 'does not delete records' do
        expect(client).not_to receive(:delete_record)

        result
      end
    end

    context 'with delete-only mode' do
      let(:mode) { :delete_only }

      it 'deletes delegated records while preserving protected apex NS records' do
        expect(client).to receive(:delete_record).with(domain, 40)
        expect(client).not_to receive(:delete_record).with(domain, 30)

        result
      end
    end

    context 'with an unsupported mode' do
      let(:mode) { :unsupported }

      it { is_expected.to be_failure }
      its(:failure) { is_expected.to include('Unsupported apply mode: unsupported') }
    end

    context 'when an API call fails persistently' do
      before do
        allow(client).to receive(:create_record).and_raise(StandardError, 'api failed')
      end

      describe 'apply result' do
        subject(:apply_result) { result.value! }

        its(:applied_actions) { is_expected.to contain_exactly(update_action) }

        # The failed action carries the API error so the CLI can explain it.
        its(:failed_actions) do
          is_expected.to contain_exactly(
            have_attributes(action: 'create', record: www_cname, message: 'api failed')
          )
        end
      end

      it 'retries with exponential backoff before giving up' do
        expect(client).to receive(:create_record).exactly(3).times.and_raise(StandardError, 'api failed')

        result
        expect(sleep_calls).to eq([1.0, 2.0])
      end
    end

    context 'when an API call fails transiently' do
      before do
        attempts = 0
        allow(client).to receive(:create_record) do
          attempts += 1
          raise StandardError, 'rate limited' if attempts == 1
        end
      end

      describe 'apply result' do
        subject(:apply_result) { result.value! }

        its(:applied_actions) { is_expected.to contain_exactly(create_action, update_action) }
        its(:failed_actions) { is_expected.to be_empty }
      end

      it 'sleeps once between the failed attempt and the retry' do
        result
        expect(sleep_calls).to eq([1.0])
      end
    end
  end

  describe '#executable_action_count' do
    subject(:executor) do
      described_class.new(client: client, domain: domain, plan: plan, remote_records: remote_records, mode: mode)
    end

    let(:client) { instance_double(DnsMadeEasy::Api::Client) }
    let(:domain) { 'example.com' }
    let(:mode) { :merge }
    let(:record) { DnsMadeEasy::Zone::Record.new(owner: 'www', type: 'CNAME', value: '@') }
    let(:plan) do
      DnsMadeEasy::Zone::Plan.new(creates: [DnsMadeEasy::Zone::PlanAction.new(action: 'create', record: record)])
    end
    let(:remote_records) { DnsMadeEasy::Zone::RemoteRecords.new }

    its(:executable_action_count) { is_expected.to eq(1) }
  end
end
