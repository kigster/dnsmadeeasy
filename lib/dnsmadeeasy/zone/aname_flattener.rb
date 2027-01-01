# frozen_string_literal: true

require 'dry/monads'
require 'resolv'
require 'dnsmadeeasy/zone/record'

module DnsMadeEasy
  module Zone
    # Flattens ANAME records into resolved A records for RFC-portable
    # exports. Resolution is a point-in-time snapshot, so every conversion
    # is reported as a notice.
    class AnameFlattener
      include Dry::Monads[:result]

      # @param records [Array<Record>] records to flatten
      # @param domain [String] zone that an "@" target refers to
      # @param resolver [#call, nil] maps a host name to an array of addresses
      def initialize(records, domain:, resolver: nil)
        @records = records
        @origin = "#{domain.delete_suffix('.')}."
        @resolver = resolver || default_resolver
      end

      def call
        flattened = []
        notices = []

        records.each do |record|
          if record.type == 'ANAME'
            host = record.value == '@' ? origin : record.value
            addresses = resolve(host)
            return Failure(["Unable to resolve ANAME target #{host} for --strict-rfc export"]) if addresses.empty?

            addresses.each { |address| flattened << record.new(type: 'A', value: address) }
            notices << flatten_notice(record, addresses)
          else
            flattened << record
          end
        end

        Success([flattened, notices])
      end

      private

      attr_reader :records,
                  :origin,
                  :resolver

      def resolve(host)
        resolver.call(host)
      rescue Resolv::ResolvError
        []
      end

      def flatten_notice(record, addresses)
        "Flattened ANAME #{record.owner} -> #{record.value} into A #{addresses.join(', ')} (point-in-time snapshot)"
      end

      def default_resolver
        lambda do |target|
          Resolv::DNS.open do |dns|
            dns.getresources(target, Resolv::DNS::Resource::IN::A).map { |resource| resource.address.to_s }
          end
        end
      end
    end
  end
end
