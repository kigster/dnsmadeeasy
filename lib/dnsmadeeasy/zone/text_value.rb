# frozen_string_literal: true

module DnsMadeEasy
  module Zone
    # Converts TXT and SPF values between quoted text and the plain value that
    # Record holds.
    #
    # DNS limits one quoted string to 255 characters, so longer text is stored
    # as several strings. The API splits it by itself and marks each break with
    # "", while zone files put a space between the strings.
    #
    # Every break is dropped, as SPF and DKIM readers do. Formats that keep one
    # item per string, such as DNS-SD, are not preserved.
    module TextValue
      # Longest string that DNS allows (RFC 1035, section 3.3). The limit is in
      # octets; values are expected to be ASCII.
      MAX_STRING_LENGTH = 255

      # Where one quoted string ends and the next begins; \" is a literal quote.
      STRING_BREAK = /(?<!\\)"\s*"/

      # One string's worth of text, never splitting an escape (\" or \065).
      STRING_CHUNK = /(?:\\\d{3}|\\.|.){1,#{MAX_STRING_LENGTH}}/mo

      class << self
        # @example
        #   TextValue.parse('"v=DKIM1; p=abc" "def"')  # => 'v=DKIM1; p=abcdef'
        #
        # @param text [String] quoted text from the API or a zone file
        # @return [String] the value without quotes, its strings joined
        def parse(text)
          text.delete_prefix('"').delete_suffix('"').gsub(STRING_BREAK, '')
        end

        # @param value [String] plain value, or one that is already quoted
        # @return [String] zone-file text, split into strings DNS allows
        def quote(value)
          return value if value.start_with?('"') && value.end_with?('"')

          value.scan(STRING_CHUNK).map { |string| %("#{string}") }.join(' ')
        end
      end
    end
  end
end
