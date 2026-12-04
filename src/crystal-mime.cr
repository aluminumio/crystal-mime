require "http/headers" # mime/multipart uses HTTP::Headers without requiring it
require "mime/multipart"
require "time"
require "quoted_printable"
require "./rfc2047"

# `MIME` Provides raw email parsing capabilities
module MIME
  VERSION = "0.1.17"

  struct Email
    property from
    property to
    property subject
    property datetime
    property body_html
    property body_text
    property attachments
    property headers

    def initialize(@from : String, @to : String, @subject : String, @datetime : Time | Nil,
                   @body_html : String | Nil, @body_text : String | Nil, @attachments : Array(String), @headers : Hash(String, String))
    end
  end

  # Support easy access with String
  # Convert bare LF line endings to CRLF in a single pass. Returns the
  # input unchanged (no copy) when it is already CRLF-only — the common
  # case for mail received over SMTP. Lone CRs pass through untouched,
  # matching the previous gsub(/\r\n/, "\n").gsub(/\n/, "\r\n") behavior
  # without its three full-body copies.
  def self.normalize_crlf(data : String) : String
    bytes = data.to_slice
    needs_fix = false
    i = 0
    while i < bytes.size
      if bytes[i] == 0x0A_u8 && (i == 0 || bytes[i - 1] != 0x0D_u8)
        needs_fix = true
        break
      end
      i += 1
    end
    return data unless needs_fix

    String.build(data.bytesize + 64) do |str|
      prev = 0_u8
      bytes.each do |b|
        str.write_byte 0x0D_u8 if b == 0x0A_u8 && prev != 0x0D_u8
        str.write_byte b
        prev = b
      end
    end
  end

  def self.parse_raw(mime_str : String)
    self.parse_raw(IO::Memory.new(mime_str))
  end

  # Support efficient access as IO Stream
  # Mail looks like:
  # Content-Type=multipart%2Fmixed%3B+boundary%3D%22------------020601070403020003080006%22&Date=Fri%2...
  def self.parse_raw(mime_io : IO, boundary : String | Nil = nil)
    # Read headers in KEY: VAL format. RFC end is \n\n
    headers = Hash(String, String).new
    last_key = "MISSING"
    mime_io.each_line do |line|
      if line.starts_with?(/[\t ]/) # Can have leading spaces or tabs
        if (last_key == "MISSING")
          puts "Unlikely that this is intended. Seeing line without a key:\n#{line}"
        end
        # Unfold (RFC 5322 §2.2.3): the CRLF goes, one space stays.
        headers[last_key] += " " + line.lstrip
      elsif line.blank?
        break
      else
        # RFC 5322 §2.2: the colon may be followed by zero or more WSP —
        # "Key:value" is legal. Split on the colon alone and strip
        # leading whitespace from the value (Postel: parse tolerantly).
        parts = line.split(":", 2)
        if parts.size < 2
          puts "Skipping malformed header line (no colon): #{line[0..60]}"
          next
        end
        k, v = parts[0], parts[1].lstrip
        last_key = k
        headers[k] = v
      end
    end
    # Decode encoded-words (=?UTF-8?q?Yo_=F0=9F=90=95?= => Yo 🐕) only once the
    # value is whole. Decoding each physical line as it arrived left every
    # word on a folded continuation line encoded.
    headers.transform_values! { |v| RFC2047.decode(v) }

    parts = Hash(String, String).new
    body = nil
    content_type = headers["Content-Type"]?
    if (boundary = is_multipart(content_type))
      # MIME::Multipart::Parser requires strict CRLF line endings:
      # https://github.com/crystal-lang/crystal/blob/master/src/mime/multipart/parser.cr
      mime = normalize_crlf(mime_io.gets_to_end)
      mime_io = IO::Memory.new(mime)

      parser = MIME::Multipart::Parser.new(mime_io, boundary)
      while parser.has_next?
        parser.next do |headers, io|
          # RFC 2045 §5.2: a body part with no Content-Type defaults to
          # "text/plain; charset=us-ascii" — it is not an error. This was a
          # raising lookup, so one such part aborted the parse of the whole
          # message.
          content_type = (headers["Content-Type"]? || "text/plain").split("; ", 2).first
          content_transfer_encoding = headers["Content-Transfer-Encoding"]?
          content = io.gets_to_end
          # TODO: Handle the decoding of other content-transfer-encodings now.
          case content_transfer_encoding
          when "quoted-printable"
            # RFC2045 Section 6.7 (Quoted Printable or quoted-printable).
            # See also: https://www.hjp.at/doc/rfc/rfc1521.html
            parts[content_type] = QuotedPrintable.decode_string(content)
          when "base64"
            parts[content_type] = Base64.decode_string(content)
          else
            parts[content_type] = content
          end
        end
      end
    else
      body = mime_io.gets_to_end
    end

    return {headers: headers, parts: parts, body: body}
  end

  def self.mail_object_from_raw(raw_mime_data)
    parsed = parse_raw(raw_mime_data)
    # return Email.new(from: "", to: "", subject: "", datetime: nil, body_html: "", body_text: "", attachments: [] of String)
    if parsed[:headers]["Date"]?
      datetime = Time::Format::RFC_2822.parse(parsed[:headers]["Date"])
    else
      datetime = nil
    end
    # puts parsed.inspect
    # Absent originator/destination fields yield "", never a raise. RFC 5322
    # §3.6 makes only `From:` and `Date:` mandatory — `To:`/`Cc:`/`Bcc:` are
    # OPTIONAL, so a Bcc-only message legitimately has no `To:` at all, and
    # DSNs frequently omit it. `From:` is mandatory but real mail violates
    # that, and a parser is the wrong place to enforce it: refusing to parse
    # loses the whole message, while "" lets the caller decide. The `recipient`
    # fallback is likewise optional — it used to be a raising lookup, so a
    # message with neither `To:` nor `recipient` raised KeyError("recipient"),
    # which is confusing on top of being wrong.
    Email.new(from: parsed[:headers]["From"]? || "",
      to: parsed[:headers]["To"]? || parsed[:headers]["recipient"]? || "",
      subject: parsed[:headers]["Subject"]? || "",
      datetime: datetime,
      body_html: parsed[:parts]["text/html"]?,
      body_text: parsed[:parts]["text/plain"]?,
      attachments: [] of String,
      headers: parsed[:headers]
    )
  end

  def self.is_multipart(content_type : Nil)
    return nil
  end

  def self.is_multipart(content_type : String)
    if content_type =~ /^multipart/
      "#{MIME::Multipart.parse_boundary(content_type)}"
    else
      nil
    end
  end
end
