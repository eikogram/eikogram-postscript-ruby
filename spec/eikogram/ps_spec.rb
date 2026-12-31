# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Ps do
  describe ".parse" do
    let(:eps_source) do
      <<~PS
        %!PS-Adobe-3.0 EPSF-3.0
        %%BoundingBox: 0 0 100 50
        %%Title: T
        %%LanguageLevel: 2
        %%EndComments
        1 2 moveto
        shfill
        showpage
        %%EOF
      PS
    end

    {
      "Ctrl-D" => "\x04",
      "UTF-8 BOM" => "\uFEFF",
      "PJL" => "\e%-12345X@PJL ENTER LANGUAGE=POSTSCRIPT\r\n",
    }.each do |name, prefix|
      it "reads the DSC header after a #{name} prefix" do
        program = described_class.parse(prefix + eps_source)

        expect(program.header.bounding_box).to eq([0.0, 0.0, 100.0, 50.0])
        expect(program.header.title).to eq("T")
        violations = described_class.level_violations(program)
        expect(violations.map(&:keyword)).to eq(["shfill"])
        eps = described_class.serialize(program, eps: true)
        header, body = eps.split("%%EndComments\n", 2)
        expect(header).to include("%%BoundingBox: 0 0 100 50\n")
        expect(body).not_to include("%%BoundingBox")
      end
    end

    it "keeps a signature inside a string and subsequent DSC in the body" do
      program = described_class.parse("(%!PS) show\n%%Title: Body\n")

      expect(program.body.first.value).to eq("%!PS")
      expect(program.header.title).to be_nil
    end

    it "keeps the operands and operator after a CR-terminated comment" do
      program = described_class.parse("%comment\r1 2 moveto")

      number = described_class::Model::Literals::Number
      moveto = described_class::Model::Operators::Path::Moveto
      expect(program.body.map(&:class)).to eq([number, number, moveto])
    end

    it "preserves the DSC header and font selection in a CR-only EPS file" do
      source = "%!PS-Adobe-3.0 EPSF-3.0\r%%BoundingBox: 0 0 10 10\r" \
               "%%EndComments\r/Helvetica findfont 9 scalefont setfont\r"
      program = described_class.parse(source)

      expect(program.header.bounding_box).to eq([0, 0, 10, 10])
      fonts = described_class::FontInventory.call(program)
      expect(fonts.map(&:name)).to eq(["Helvetica"])
      expect(described_class.serialize(program).split.join(" "))
        .to include("/Helvetica findfont 9 scalefont setfont")
    end
  end

  describe ".level_violations" do
    let(:program) { described_class.parse("0 0 moveto shfill") }
    let(:header_program) do
      described_class.parse("%!PS\n%%LanguageLevel: 2\n0 0 moveto shfill\n")
    end
    let(:shfill_violation) do
      Eikogram::Ps::LevelViolation.new(keyword: "shfill", level: 3)
    end

    it "returns the validator's violations" do
      result = described_class.level_violations(program, level: 2)

      expect(result).to eq(
        Eikogram::Ps::Validation::Levels.violations(program, level: 2),
      )
      expect(result).to eq([shfill_violation])
    end

    it "uses the header language level by default" do
      expect(described_class.level_violations(header_program))
        .to eq([shfill_violation])
    end

    it "defaults to level 3 without a header" do
      expect(described_class.level_violations(program)).to eq([])
    end

    it "passes an explicit level through to override the header" do
      expect(described_class.level_violations(header_program, level: 3))
        .to eq([])
    end

    it "rejects an explicit level outside 1..3" do
      expect do
        described_class.level_violations(header_program, level: 4)
      end.to raise_error(ArgumentError)
    end

    it "reports operators nested in dictionaries, procedures and arrays" do
      program = described_class.parse(
        "%!PS\n%%LanguageLevel: 1\n<< /x { shfill } >> pop\n[ shfill ] pop\n",
      )

      expect(described_class.level_violations(program)).to contain_exactly(
        Eikogram::Ps::LevelViolation.new(keyword: "shfill", level: 3),
        Eikogram::Ps::LevelViolation.new(keyword: "shfill", level: 3),
      )
    end
  end
end
