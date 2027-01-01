# frozen_string_literal: true

require 'spec_helper'
require 'dnsmadeeasy/zone/text_value'

RSpec.describe DnsMadeEasy::Zone::TextValue do
  describe '.parse' do
    {
      '"v=spf1 ~all"' => 'v=spf1 ~all',
      'unquoted' => 'unquoted',
      '"one""two"' => 'onetwo',
      '"one" "two"' => 'onetwo',
      "\"one\"\n\t\"two\"" => 'onetwo',
      '"ends with a space " "two"' => 'ends with a space two',
      '"say \"\" twice"' => 'say \"\" twice',
      '"one\"" "two"' => 'one\"two'
    }.each do |text, value|
      it("reads #{text.inspect}") { expect(described_class.parse(text)).to eq(value) }
    end
  end

  describe '.quote' do
    subject(:quoted) { described_class.quote(value) }

    context 'with up to 255 characters' do
      let(:value) { 'a' * 255 }

      it { is_expected.to eq(%("#{'a' * 255}")) }
    end

    context 'with more than 255 characters' do
      let(:value) { "#{'a' * 255}b" }

      it { is_expected.to eq(%("#{'a' * 255}" "b")) }
    end

    context 'with an escaped quote on the 255-character boundary' do
      let(:value) { "#{'a' * 254}\\\"b" }

      it { is_expected.to eq(%("#{'a' * 254}\\"" "b")) }
    end

    context 'with a numeric escape on the 255-character boundary' do
      let(:value) { "#{'a' * 254}\\195b" }

      it { is_expected.to eq(%("#{'a' * 254}\\195" "b")) }
    end

    context 'with a value that is already quoted' do
      let(:value) { '"v=spf1 ~all"' }

      it { is_expected.to eq('"v=spf1 ~all"') }
    end
  end
end
