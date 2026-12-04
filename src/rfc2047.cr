require "base64"
require "quoted_printable"

module RFC2047
  # The charset is an RFC 2047 token ("_" included: shift_jis, iso-2022-jp).
  WORD = /=\?([^?\s]+)\?([BbQq])\?([!->@-~]*)\?=/

  # Whitespace between two encoded-words is not text (RFC 2047 §6.2), whatever
  # their charsets: "=?a?Q?x?= =?b?Q?y?=" displays as "xy".
  BETWEEN_WORDS = /(?<=\?=)[ \t\r\n]+(?==\?)/

  # Decodes a string, +from+, containing RFC 2047 encoded words into UTF-8
  # (+target+ is kept for callers and, as before, not used). Each word is converted FROM ITS OWN charset: Japanese mail often
  # encodes headers as iso-2022-jp or shift_jis, and returning those bytes as
  # if they were UTF-8 is mojibake. A word that cannot be decoded (unknown
  # charset, bad base64) is left in its encoded form, as before.
  def self.decode(from : String, target : String = "utf-8")
    from.gsub(BETWEEN_WORDS, "").gsub(WORD) do |word, match|
      begin
        # RFC 2231 §5: a charset may carry a language suffix ("utf-8*ja").
        charset = match[1].split('*').first
        text = match[3]
        bytes = case match[2].downcase
                when "b" then Base64.decode(text)
                  # RFC 2047 §4.2: in Q, "_" is a space.
                else QuotedPrintable.decode(text.tr("_", " "))
                end
        # `next`, not `return`: inside a gsub block `return` leaves decode()
        # itself on the first match, discarding every later encoded-word and any
        # plain text after it -- including the <addr-spec> on a From: header.
        next String.new(bytes, charset, invalid: :skip)
      rescue ArgumentError | Base64::Error
        word
      end
    end
  end

  class Unparseable < RuntimeError
    def initialize(@from : String)
    end
  end
end
