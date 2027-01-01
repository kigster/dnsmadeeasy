# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DnsMadeEasy::Zone::RemoteAdapter do
  describe '#call' do
    subject(:result) { described_class.new(response, domain: domain, default_ttl: 300).call }

    let(:domain) { 'example.com' }
    let(:response) do
      {
        'data' => [
          { 'id' => 1, 'name' => '', 'type' => 'A', 'value' => '203.0.113.10', 'ttl' => 300 },
          { 'id' => 2, 'name' => 'www', 'type' => 'CNAME', 'value' => '@' },
          { 'id' => 3, 'name' => '', 'type' => 'MX', 'value' => 'mail.example.com.', 'mxLevel' => 10 },
          { 'id' => 4, 'name' => 'redirect', 'type' => 'HTTPRED', 'value' => 'https://example.com/' },
          { 'id' => 5, 'name' => 'send', 'type' => 'TXT', 'value' => '"v=spf1 include:amazonses.com ~all"' }
        ]
      }
    end

    it { is_expected.to be_success }

    describe 'remote records' do
      subject(:remote_records) { result.value! }

      its(:warnings) { is_expected.to include('Omitted HTTPRED record redirect -> https://example.com/') }

      describe 'records' do
        subject(:records) { remote_records.records }

        it { is_expected.to include(DnsMadeEasy::Zone::Record.new(owner: '@', type: 'A', value: '203.0.113.10')) }
        it { is_expected.to include(DnsMadeEasy::Zone::Record.new(owner: 'www', type: 'CNAME', value: '@')) }
        it { is_expected.to include(DnsMadeEasy::Zone::Record.new(owner: '@', type: 'MX', value: 'mail.example.com.', priority: 10)) }
        it { is_expected.not_to include(have_attributes(type: 'HTTPRED')) }

        # DME embeds zone-file quotes in TXT/SPF values; Record stores them unquoted.
        it { is_expected.to include(DnsMadeEasy::Zone::Record.new(owner: 'send', type: 'TXT', value: 'v=spf1 include:amazonses.com ~all')) }
        it { is_expected.not_to include(have_attributes(value: start_with('"'))) }
      end

      describe 'provider record' do
        subject(:provider_record) { remote_records.provider_records.first }

        its(:provider_id) { is_expected.to eq(1) }
        its(:source_id) { is_expected.to eq('dns-made-easy') }
      end
    end

    # DME stores targets relative to the zone, so an empty one is the apex.
    context 'with targets inside the zone' do
      subject(:records) { result.value!.records }

      let(:response) do
        {
          'data' => [
            { 'id' => 1, 'name' => 'empty-cname', 'type' => 'CNAME', 'value' => '' },
            { 'id' => 2, 'name' => 'empty-aname', 'type' => 'ANAME', 'value' => '' },
            { 'id' => 3, 'name' => 'absolute', 'type' => 'CNAME', 'value' => 'example.com.' },
            { 'id' => 4, 'name' => 'relative', 'type' => 'CNAME', 'value' => 'app' },
            { 'id' => 5, 'name' => 'external', 'type' => 'CNAME', 'value' => 'cdn.example.net.' }
          ]
        }
      end

      it { is_expected.to include(have_attributes(owner: 'empty-cname', type: 'CNAME', value: '@')) }
      it { is_expected.to include(have_attributes(owner: 'empty-aname', type: 'ANAME', value: '@')) }
      it { is_expected.to include(have_attributes(owner: 'absolute', value: '@')) }
      it { is_expected.to include(have_attributes(owner: 'relative', value: 'app.example.com.')) }
      it { is_expected.to include(have_attributes(owner: 'external', value: 'cdn.example.net.')) }
    end

    %w[ANAME CNAME MX NS PTR SRV].each do |type|
      context "with #{type} targets inside the zone" do
        subject(:values) { result.value!.records.map(&:value) }

        let(:response) do
          { 'data' => ['', 'app.dev'].map { |value| { 'name' => 'host', 'type' => type, 'value' => value } } }
        end

        it { is_expected.to eq(%w[@ app.dev.example.com.]) }
      end
    end

    context 'with an empty address' do
      let(:response) { { 'data' => [{ 'id' => 1, 'name' => 'app', 'type' => 'A', 'value' => '' }] } }

      it { is_expected.to be_failure }
    end

    context 'with an unsupported provider record type' do
      let(:response) { { 'data' => [{ 'id' => 5, 'name' => '@', 'type' => 'CAA', 'value' => '0 issue "letsencrypt.org"' }] } }

      it { is_expected.to be_failure }

      describe 'errors' do
        subject(:errors) { result.failure }

        it { is_expected.to include('Unsupported DNS Made Easy record type: CAA') }
      end
    end
  end
end
