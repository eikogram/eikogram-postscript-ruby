# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::FormatNumber do
  it "formats integers without decimals" do
    expect(described_class.call(10)).to eq("10")
  end

  it "formats floats to 4 decimals with trailing zeros stripped" do
    expect(described_class.call(3.14)).to eq("3.14")
    expect(described_class.call(3.14159265)).to eq("3.1416")
    expect(described_class.call(2.5)).to eq("2.5")
  end

  it "normalizes values that round to zero at 4 decimals" do
    expect(described_class.call(-0.00001)).to eq("0")
    expect(described_class.call(0.00001)).to eq("0")
  end

  it "normalizes negative zero" do
    expect(described_class.call(-0.0)).to eq("0")
  end

  it "prints 0 for negatives that round to zero at 4 decimals" do
    expect(described_class.call(-0.00001)).to eq("0")
    expect(described_class.call(-0.00004)).to eq("0")
    expect(described_class.call(-0.0001)).to eq("-0.0001")
  end

  it "raises on non-finite numbers" do
    expect do
      described_class.call(Float::NAN)
    end.to raise_error(ArgumentError)
    expect do
      described_class.call(Float::INFINITY)
    end.to raise_error(ArgumentError)
  end
end
