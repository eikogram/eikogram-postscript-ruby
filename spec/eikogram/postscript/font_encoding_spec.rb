# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::FontEncoding do
  let(:standard) { described_class::STANDARD }
  let(:latin1) { described_class::ISO_LATIN1 }

  it "decodes the bytes of an octal-escaped show string" do
    show = Eikogram::Postscript.parse('(caf\351) show').body.last
    expect(latin1.glyph_names(show.text.bytes)).to eq(%w[c a f eacute])
    expect(standard.glyph_names(show.text.bytes)).to eq(%w[c a f Oslash])
  end

  it "uses one name per byte, even for a UTF-8 string" do
    expect(latin1.glyph_names("é")).to eq(%w[Atilde copyright])
    expect(latin1.glyph_names("")).to eq([])
  end

  it "maps StandardEncoding punctuation, ligatures and unused slots" do
    codes = [0, 32, 39, 45, 96, 127, 169, 174, 175, 208, 251, 255]
    expect(standard.glyph_names(codes)).to eq(
      %w[.notdef space quoteright hyphen quoteleft .notdef quotesingle
         fi fl emdash germandbls .notdef],
    )
  end

  it "includes the PostScript Latin-1 accents and duplicate space" do
    codes = [45, 96, 143, 144, 145, 153, 159, 160, 173, 198, 255]
    expect(latin1.glyph_names(codes)).to eq(
      %w[minus quoteleft .notdef dotlessi grave .notdef caron space
         hyphen AE ydieresis],
    )
  end

  it "shares both complete built-in vectors across Ractors" do
    [standard, latin1].each do |encoding|
      expect(encoding.vector.size).to eq(256)
      expect(Ractor.shareable?(encoding)).to be(true)
    end
  end

  it "copies custom names and pads missing codes with .notdef" do
    names = [+"alpha", "beta"]
    encoding = described_class.new(names)
    names.first.replace("changed")
    names.clear
    expect(encoding.glyph_names([0, 1, 255])).to eq(%w[alpha beta .notdef])
    expect(Ractor.shareable?(encoding)).to be(true)
  end

  it "overrides only the requested slots in a new vector" do
    custom = standard.with_overrides(65 => "Alpha", 66 => "Beta")
    expect(custom.glyph_names("ABC")).to eq(%w[Alpha Beta C])
    expect(standard.glyph_names("ABC")).to eq(%w[A B C])
    expect(Ractor.shareable?(custom)).to be(true)
  end

  it "rejects overrides outside the byte range" do
    [-1, 256].each do |code|
      expect { standard.with_overrides(code => "X") }
        .to raise_error(ArgumentError)
    end
  end
end
