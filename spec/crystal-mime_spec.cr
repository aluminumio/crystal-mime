require "./spec_helper"

describe MIME do
  # [RFT1341](https://datatracker.ietf.org/doc/html/rfc1341#page-75)
  it "Ensure test mail is RFC 1341 compliant" do
    # Ensure CRLF's are present in test:
    f = File.read("spec/test-mime1.email")
    crlf = f.gsub(/\r\n/, "\n").gsub(/\n/, "\r\n")
    f.should eq(crlf)
  end

  # From [Email for Users & Programmers](https://rand-mh.sourceforge.io/book/overall/mulmes.html)
  it "Parses test1 email" do
    # Ensure CRLF's are present in test:
    f = File.read("spec/test-mime1.email")
    crlf = f.gsub(/\r\n/, "\n").gsub(/\n/, "\r\n")

    email = MIME.mail_object_from_raw(crlf)
    email.from.should eq("Jerry Peek <jerry@ora.com>")

    # puts email.inspect
    # puts "body: #{email.body_text}"
    body_text = email.body_text
    body_text.should be_a(String)
    body_text && body_text.should start_with("We've just released")

    true.should eq(true)
  end

  it "Follows RFC 2047" do
    str = RFC2047.decode("=?UTF-8?q?Yo_=F0=9F=90=95?=")
    str.should eq("Yo 🐕")
  end

  it "decodes every encoded-word, not only the first" do
    # Three adjacent B-words then the addr-spec. The expected value is what
    # Python's email.header produces for the same bytes -- an independent
    # decoder, not this one. The old `return` inside the gsub block exited
    # decode() after the first word and dropped the other two AND the address.
    hdr = "=?UTF-8?B?44OG44K544OI?= =?UTF-8?B?6YCB5L+h6ICF?= =?UTF-8?B?77yI44K144Oz44OX44Or77yJ?= <sender@example.com>"
    RFC2047.decode(hdr).should eq("テスト送信者（サンプル） <sender@example.com>")
  end

  it "keeps plain text that follows an encoded-word" do
    # The address after a non-ASCII display name is the whole point of the
    # header; it was being thrown away.
    RFC2047.decode("=?UTF-8?B?44OG44K544OI?= <sender@example.com>").should eq "テスト <sender@example.com>"
  end

  it "decodes each word from its own charset" do
    # Expected values from Python's email.header for the same bytes.
    RFC2047.decode("=?ISO-2022-JP?B?GyRCJUYlOSVIGyhC?=").should eq "テスト"
    RFC2047.decode("=?shift_jis?B?g2WDWINn?=").should eq "テスト"
    RFC2047.decode("=?utf-8*ja?Q?=E3=83=86?=").should eq "テ"
  end

  it "joins words of different charsets with no space between them" do
    RFC2047.decode("=?ISO-2022-JP?B?GyRCJUYlOSVIGyhC?= =?utf-8?Q?=E3=83=86?=").should eq "テストテ"
  end

  it "leaves a word with an unknown charset encoded" do
    RFC2047.decode("=?x-no-such-charset?Q?abc?= ok").should eq "=?x-no-such-charset?Q?abc?= ok"
  end

  it "decodes a subject folded across lines (2026-12-04 production case)" do
    raw = "Subject: =?utf-8?Q?=E3=80=90=E9=87=8D=E8=A6=81=E3=80=91_Windows_Defender_=E8=AD=A6?=\r\n" \
          " =?utf-8?Q?=E5=91=8A=EF=BC=9A=E8=84=85=E5=A8=81=E3=81=8C=E6=A4=9C?=\r\n" \
          " =?utf-8?Q?=E5=87=BA=E3=81=95=E3=82=8C=E3=81=BE=E3=81=97=E3=81=9F?=\r\n" \
          " =?utf-8?Q?=EF=BC=88#DX4K9R2P_=2F_=E6=9C=AC=E6=97=A523=3A59=E3=81=BE?=\r\n" \
          " =?utf-8?Q?=E3=81=A7=EF=BC=89?=\r\n\r\nbody\r\n"
    MIME.parse_raw(raw)[:headers]["Subject"].should eq "【重要】 Windows Defender 警告：脅威が検出されました（#DX4K9R2P / 本日23:59まで）"
  end

  it "keeps one space where a plain-text header was folded" do
    MIME.parse_raw("Subject: Hello\r\n world\r\n\r\nbody\r\n")[:headers]["Subject"].should eq "Hello world"
  end

  it "leaves a header with no encoded-word untouched" do
    RFC2047.decode("\"Plain Name\" <info@example.com>").should eq "\"Plain Name\" <info@example.com>"
  end

  describe ".normalize_crlf" do
    it "returns the same object when input is already CRLF-only (no copy)" do
      input = "a\r\nb\r\nc"
      MIME.normalize_crlf(input).should be(input)
    end

    it "converts bare LF to CRLF" do
      MIME.normalize_crlf("a\nb\nc").should eq("a\r\nb\r\nc")
    end

    it "handles mixed LF and CRLF" do
      MIME.normalize_crlf("a\r\nb\nc").should eq("a\r\nb\r\nc")
    end

    it "handles LF at start of input" do
      MIME.normalize_crlf("\nabc").should eq("\r\nabc")
    end

    it "leaves lone CR untouched (matches previous gsub behavior)" do
      input = "a\rb\r\nc"
      MIME.normalize_crlf(input).should be(input)
    end

    it "matches the previous double-gsub on the test corpus" do
      f = File.read("spec/test-mime1.email")
      lf_only = f.gsub(/\r\n/, "\n")
      MIME.normalize_crlf(lf_only).should eq(lf_only.gsub(/\r\n/, "\n").gsub(/\n/, "\r\n"))
    end

    it "parses a multipart email given with LF-only line endings" do
      lf_email = File.read("spec/test-mime1.email").gsub(/\r\n/, "\n")
      email = MIME.mail_object_from_raw(lf_email)
      email.from.should eq("Jerry Peek <jerry@ora.com>")
      body_text = email.body_text
      body_text.should be_a(String)
      body_text && body_text.should start_with("We've just released")
    end
  end

  describe "header parse tolerance (RFC 5322 §2.2)" do
    it "parses a header with no space after the colon" do
      parsed = MIME.parse_raw("Auto-Submitted:auto-replied\r\nFrom: a@b.c\r\n\r\nbody")
      parsed[:headers]["Auto-Submitted"].should eq("auto-replied")
      parsed[:headers]["From"].should eq("a@b.c")
    end

    it "strips extra whitespace after the colon" do
      parsed = MIME.parse_raw("Subject:   padded\r\n\r\nbody")
      parsed[:headers]["Subject"].should eq("padded")
    end

    it "preserves colons inside the value" do
      parsed = MIME.parse_raw("Subject: Re: foo: bar\r\n\r\nbody")
      parsed[:headers]["Subject"].should eq("Re: foo: bar")
    end

    it "skips a header line with no colon instead of raising" do
      parsed = MIME.parse_raw("Garbage line without colon\r\nFrom: a@b.c\r\n\r\nbody")
      parsed[:headers]["From"].should eq("a@b.c")
    end
  end
end

# RFC 5322 §3.6 defines which header fields are mandatory and which are not.
# Only `Date:` and `From:` are required; every destination field — `To:`,
# `Cc:`, `Bcc:` — is optional. A parser that raises on an absent optional
# field rejects legal mail, and one that raises on an absent *mandatory*
# field loses a whole message to a defect it cannot fix. Parse tolerantly.
describe "MIME header requirements (RFC 5322 §3.6)" do
  it "parses a message with no To: — destination fields are optional" do
    # A Bcc-only message has no To: at all. DSNs also frequently omit it.
    raw = "From: <MAILER-DAEMON@remote.test>\r\nSubject: Undelivered\r\n\r\nfailed\r\n"
    email = MIME.mail_object_from_raw(raw)
    email.to.should eq("")
    email.from.should eq("<MAILER-DAEMON@remote.test>")
  end

  it "falls back to a `recipient` header when To: is absent" do
    raw = "From: <a@b.test>\r\nrecipient: <c@d.test>\r\nSubject: S\r\n\r\nbody\r\n"
    MIME.mail_object_from_raw(raw).to.should eq("<c@d.test>")
  end

  it "parses a message with neither To: nor recipient" do
    # The regression: this raised KeyError("recipient") — a confusing name for
    # a message whose only real oddity was having no To:.
    raw = "From: <a@b.test>\r\nSubject: S\r\n\r\nbody\r\n"
    MIME.mail_object_from_raw(raw).to.should eq("")
  end

  it "parses a message with no From:, though RFC 5322 requires one" do
    # Mandatory per the RFC, absent in the wild. Surfacing "" lets the caller
    # decide; raising here would discard the message and everything in it.
    raw = "To: <c@d.test>\r\nSubject: S\r\n\r\nbody\r\n"
    email = MIME.mail_object_from_raw(raw)
    email.from.should eq("")
    email.to.should eq("<c@d.test>")
  end

  it "parses a message with no Subject: — also optional" do
    raw = "From: <a@b.test>\r\nTo: <c@d.test>\r\n\r\nbody\r\n"
    MIME.mail_object_from_raw(raw).subject.should eq("")
  end

  it "parses a message with only the mandatory fields" do
    raw = "From: <a@b.test>\r\nDate: Fri, 14 Aug 2026 05:00:00 +0000\r\n\r\nbody\r\n"
    email = MIME.mail_object_from_raw(raw)
    email.from.should eq("<a@b.test>")
    email.datetime.should_not be_nil
    email.to.should eq("")
  end

  it "parses a message with no headers at all" do
    MIME.mail_object_from_raw("\r\nnaked body\r\n").from.should eq("")
  end

  it "defaults a Content-Type-less body part to text/plain (RFC 2045 §5.2)" do
    # A part without Content-Type is not an error; it defaults to
    # text/plain. This used to raise and abort the whole message's parse.
    raw = "From: <a@b.test>\r\nTo: <c@d.test>\r\n" \
          "Content-Type: multipart/mixed; boundary=\"zz\"\r\n\r\n" \
          "--zz\r\n\r\nbare part\r\n--zz--\r\n"
    email = MIME.mail_object_from_raw(raw)
    email.body_text.should_not be_nil
  end

  it "still keeps every header available in the headers hash" do
    raw = "From: <a@b.test>\r\nX-Custom: kept\r\n\r\nbody\r\n"
    headers = MIME.parse_raw(raw)[:headers]
    headers["X-Custom"]?.should eq("kept")
    headers["To"]?.should be_nil
  end
end
