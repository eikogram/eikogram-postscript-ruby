# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::ColorSpace do
  def literal(source)
    Eikogram::Postscript.parse(source).body.first
  end

  def space(source)
    described_class.from_literal(literal(source))
  end

  { "DeviceGray" => 1, "DeviceRGB" => 3,
    "DeviceCMYK" => 4 }.each do |family, count|
    it "reads #{family} from a name and an array" do
      ["/#{family}", "[/#{family}]"].each do |source|
        color_space = space(source)
        expect(color_space.family).to eq(family)
        expect(color_space.components).to eq(count)
        expect(color_space).to be_frozen
      end
    end
  end

  { "CIEBasedA" => 1, "CIEBasedABC" => 3,
    "CIEBasedDEF" => 3, "CIEBasedDEFG" => 4 }.each do |family, count|
    it "keeps #{family} parameters without evaluating procedures" do
      source = "[/#{family} << /WhitePoint [1 1 1] /DecodeA {dup} >>]"
      color_space = space(source)
      expect(color_space.family).to eq(family)
      expect(color_space.components).to eq(count)
      expect(color_space.parameters["WhitePoint"]).to eq(literal("[1 1 1]"))
      expect(color_space.parameters["DecodeA"]).to be_a(Eikogram::Postscript::Model::Literals::Procedure)
    end
  end

  it "keeps a Separation colorant, alternate and original tint procedure" do
    source = literal("[/Separation /SpotRed /DeviceCMYK {0 exch 0 0}]")
    color_space = described_class.from_literal(source)
    expect(color_space.family).to eq("Separation")
    expect(color_space.components).to eq(1)
    expect(color_space.colorants).to eq(["SpotRed"])
    expect(color_space.alternate.family).to eq("DeviceCMYK")
    expect(color_space.tint_transform).to equal(source[3])
    expect(color_space.literal).to equal(source)
  end

  it "keeps DeviceN colorants, its nested alternate and tint procedure" do
    source = literal("[/DeviceN [/Cyan /Orange] " \
                     "[/CIEBasedABC << /WhitePoint [1 1 1] >>] {pop dup dup}]")
    color_space = described_class.from_literal(source)
    expect(color_space.family).to eq("DeviceN")
    expect(color_space.components).to eq(2)
    expect(color_space.colorants).to eq(%w[Cyan Orange])
    expect(color_space.colorants).to be_frozen
    expect(color_space.alternate.family).to eq("CIEBasedABC")
    expect(color_space.tint_transform).to equal(source[3])
  end

  it "accepts a DeviceN attributes dictionary (NChannel)" do
    color_space = space("[/DeviceN [/Cyan /Spot] /DeviceCMYK {pop 0 0 0} " \
                        "<< /Subtype /NChannel " \
                        "/Process << /Components [/Cyan] >> " \
                        "/Colorants << /Spot " \
                        "[/Separation /Spot /DeviceCMYK {0 0 0}] >> >>]")
    expect(color_space.attributes["Subtype"].value).to eq("NChannel")
    expect(color_space.process_colorants).to eq(["Cyan"])
    expect(color_space.spot_colorants).to eq(["Spot"])
  end

  it "reads DeviceN attributes after a bound tint procedure" do
    color_space = space("[/DeviceN [/Spot] /DeviceGray {} bind " \
                        "<< /Subtype /NChannel >>]")
    expect(color_space.subtype).to eq("NChannel")
  end

  it "reads minimal NChannel attributes and defaults to none" do
    color_space = space("[/DeviceN [/Cyan /Spot] /DeviceCMYK {pop} " \
                        "<< /Subtype /NChannel >>]")
    expect(color_space.attributes["Subtype"].value).to eq("NChannel")
    expect(color_space.process_colorants).to eq([])
    expect(color_space.spot_colorants).to eq([])
    expect(space("[/DeviceN [/Spot] /DeviceGray {}]").attributes).to be_nil
  end

  it "keeps Separation at exactly four entries" do
    expect { space("[/Separation /Spot /DeviceGray {} /bind]") }
      .to raise_error(ArgumentError)
    expect { space("[/Separation /Spot /DeviceGray {} << >>]") }
      .to raise_error(ArgumentError)
    expect { space("[/DeviceN [/Spot] /DeviceGray {} 1]") }
      .to raise_error(ArgumentError)
  end

  {
    "/DeviceRGB" => :device, "[/CIEBasedA << >>]" => :cie,
    "[/ICCBased << /N 3 >>]" => :icc,
    "[/Separation /S /DeviceGray {}]" => :special,
    "[/Indexed /DeviceRGB 1 ()]" => :indexed, "[/Pattern]" => :pattern
  }.each do |source, policy|
    it "classifies #{source} as #{policy}" do
      expect(space(source).policy_class).to eq(policy)
    end
  end

  it "falls back from Indexed over ICCBased to the ICC device alternate" do
    color_space = space("[/Indexed " \
                        "[/ICCBased << /N 3 /Alternate /DeviceRGB >>] 1 ()]")
    expect(color_space.device_fallback.family).to eq("DeviceRGB")
  end

  it "falls back through special spaces and by size when no alternate exists" do
    separation = space("[/Separation /S [/CIEBasedA << >>] {}]")
    expect(separation.device_fallback.family).to eq("DeviceGray")
    expect(space("[/ICCBased << /N 4 >>]").device_fallback.family)
      .to eq("DeviceCMYK")
    expect(space("[/Pattern]").device_fallback).to be_nil
    expect(space("/DeviceGray").device_fallback.family).to eq("DeviceGray")
  end

  it "freezes colorant names" do
    expect(space("[/DeviceN [/Spot] /DeviceGray {}]").colorants)
      .to all(be_frozen)
  end

  it "keeps an Indexed base, high value and string lookup" do
    source = literal("[/Indexed /DeviceRGB 1 <000000ffffff>]")
    color_space = described_class.from_literal(source)
    expect(color_space.family).to eq("Indexed")
    expect(color_space.components).to eq(1)
    expect(color_space.base.family).to eq("DeviceRGB")
    expect(color_space.high_value).to eq(1)
    expect(color_space.lookup).to equal(source[3])
  end

  it "preserves an Indexed procedure lookup" do
    source = literal("[/Indexed /DeviceRGB 255 {dup dup}]")
    expect(described_class.from_literal(source).lookup).to equal(source[3])
  end

  [1, 3, 4].each do |count|
    it "reads ICCBased /N #{count} and retains the profile parameters" do
      source = literal("[/ICCBased << /N #{count} /DataSource (profile) >>]")
      color_space = described_class.from_literal(source)
      expect(color_space.family).to eq("ICCBased")
      expect(color_space.components).to eq(count)
      expect(color_space.parameters).to equal(source[1])
      expect(color_space.alternate).to be_nil
    end
  end

  it "reads an ICC alternate when supplied" do
    color_space = space("[/ICCBased << /N 3 /Alternate /DeviceRGB >>]")
    expect(color_space.alternate.family).to eq("DeviceRGB")
  end

  it "represents a colored Pattern with no numeric components" do
    color_space = space("[/Pattern]")
    expect(color_space.family).to eq("Pattern")
    expect(color_space.components).to eq(0)
    expect(color_space.base).to be_nil
  end

  it "represents an uncolored Pattern using its base components" do
    color_space = space("[/Pattern /DeviceCMYK]")
    expect(color_space.components).to eq(4)
    expect(color_space.base.family).to eq("DeviceCMYK")
  end

  it "reads a 5-element NChannel DeviceN with attributes and process" do
    color_space = space("[/DeviceN [/Cyan /Spot] /DeviceCMYK {0 0} " \
                        "<< /Subtype /NChannel " \
                        "/Process << /ColorSpace /DeviceCMYK " \
                        "/Components [/Cyan] >> >>]")
    expect(color_space.components).to eq(2)
    expect(color_space.subtype).to eq("NChannel")
    expect(color_space.attributes)
      .to be_a(Eikogram::Postscript::Model::Literals::Dictionary)
    expect(color_space.process.family).to eq("DeviceCMYK")
  end

  it "leaves attributes empty for the 4-element DeviceN form" do
    color_space = space("[/DeviceN [/Spot] /DeviceGray {}]")
    expect(color_space.attributes).to be_nil
    expect(color_space.subtype).to be_nil
    expect(color_space.process).to be_nil
  end

  it "accepts attributes without a Process entry" do
    color_space = space("[/DeviceN [/Spot] /DeviceGray {} " \
                        "<< /Subtype /DeviceN >>]")
    expect(color_space.subtype).to eq("DeviceN")
    expect(color_space.process).to be_nil
  end

  it "flags Separation /All and /None" do
    all = space("[/Separation /All /DeviceGray {}]")
    none = space("[/Separation /None /DeviceGray {}]")
    spot = space("[/Separation /Spot /DeviceGray {}]")
    expect([all.all?, all.none?]).to eq([true, false])
    expect([none.all?, none.none?]).to eq([false, true])
    expect([spot.all?, spot.none?]).to eq([false, false])
  end

  it "compares and hashes equal literal values" do
    first = space("[/DeviceN [/Spot] /DeviceGray {}]")
    second = space("[/DeviceN [/Spot] /DeviceGray {}]")
    expect(first).to eq(second)
    expect(first).to eql(second)
    expect(first.hash).to eq(second.hash)
    expect(first).not_to eq(space("/DeviceRGB"))
  end

  ["/UnknownSpace", "[]", "1", "[/DeviceRGB 1]", "[/CIEBasedA 1]",
   "[/Separation /Spot /DeviceGray 1]", "[/DeviceN [] /DeviceGray {}]",
   "[/DeviceN [/A] /DeviceGray {} 1]", "[/Separation /A /DeviceGray {} << >>]",
   "[/ICCBased << >>]", "[/ICCBased << /N 2 >>]",
   "[/Indexed /DeviceRGB 256 ()]", "[/Pattern /DeviceRGB 1]"].each do |source|
    it "rejects unsupported or malformed space #{source}" do
      expect { space(source) }.to raise_error(ArgumentError)
    end
  end
end
