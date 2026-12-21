# frozen_string_literal: true

require "yaml"
require "digest"

RSpec.describe "benchmark/corpus.yml" do # rubocop:disable RSpec/DescribeClass
  let(:manifest) do
    YAML.safe_load_file(File.expand_path("../../benchmark/corpus.yml", __dir__))
  end
  let(:files) { manifest.fetch("files") }
  let(:paths) { files.map { |entry| entry.fetch("path") } }

  it "pins the corpus repository" do
    expect(manifest.fetch("repository")).to eq("eikogram/eikogram-postsvg")
  end

  it "pins a full commit hash" do
    expect(manifest.fetch("commit")).to match(/\A\h{40}\z/)
  end

  it "contains files" do
    expect(files).not_to be_empty
  end

  it "contains exactly a path and checksum for each file" do
    expect(files.map(&:keys)).to all(contain_exactly("path", "sha256"))
  end

  it "contains only PostScript paths" do
    expect(paths).to all(match(/\.(?:ps|eps)\z/))
  end

  it "pins SHA-256 checksums" do
    checksums = files.map { |entry| entry.fetch("sha256") }
    expect(checksums).to all(match(/\A\h{64}\z/))
  end

  it "sorts paths" do
    expect(paths).to eq(paths.sort)
  end

  it "contains unique paths" do
    expect(paths).to eq(paths.uniq)
  end

  describe "unknown-operator counts" do
    # The `[%` comments out the closing `]`, leaving the array unbalanced.
    expected_error_files = ["ps2svg/new_tests/11_level2_level3.ps"]

    expected_error_files.each do |path|
      it "pins the parse error for #{path}" do
        source = read_fixture(path)

        expect { Eikogram::Postscript.parse(source) }.to raise_error(
          Eikogram::Postscript::SyntaxError, "unbalanced array_close"
        )
      end
    end

    {
      "eps2svg/img.eps" => {
        "restore" => 1,
        "save" => 1,
      },
      "ps2svg/colors.ps" => {},
      "ps2svg/example_full.ps" => {
        "MyPattern" => 1,
        "h" => 3,
        "image" => 1,
        "makepattern" => 2,
        "pat1" => 1,
        "pdict" => 2,
        "w" => 3,
        "x" => 2,
        "y" => 2,
      },
      "ps2svg/file.ps" => {
        "h" => 2,
        "w" => 2,
        "x" => 1,
        "y" => 1,
      },
      "ps2svg/img.ps" => {
        "CairoData" => 2,
        "CairoDataIndex" => 3,
        "aload" => 2,
        "array" => 4,
        "bind" => 32,
        "cairo_ascii85_file" => 2,
        "cairo_flush_ascii85_file" => 2,
        "cairo_font" => 1,
        "cairo_font_matrix" => 3,
        "cairo_point_x" => 1,
        "cairo_point_y" => 1,
        "cairo_selectfont" => 3,
        "cairo_store_point" => 4,
        "concatmatrix" => 1,
        "copy" => 2,
        "currentpagedevice" => 2,
        "flushfile" => 1,
        "image" => 1,
        "imagemask" => 1,
        "languagelevel" => 1,
        "mark" => 2,
        "null" => 1,
        "pdfmark" => 2,
        "rectclip" => 1,
        "selectfont" => 1,
        "setcachedevice" => 1,
        "setpagedevice" => 1,
        "status" => 1,
        "type" => 1,
        "where" => 5,
      },
      "ps2svg/new_tests/01_paths.ps" => {
        "evenodd" => 1,
      },
      "ps2svg/new_tests/02_transforms.ps" => {},
      "ps2svg/new_tests/03_clipping.ps" => {
        "angle" => 1,
        "rectfill" => 1,
      },
      "ps2svg/new_tests/04_text_fonts.ps" => {},
      "ps2svg/new_tests/05_images.ps" => {
        "DataString" => 1,
        "currentfile" => 2,
        "filter" => 2,
        "image" => 1,
      },
      "ps2svg/new_tests/06_color_shading.ps" => {
        "rectclip" => 1,
        "rectfill" => 1,
      },
      "ps2svg/new_tests/07_patterns.ps" => {
        "MyPatternType1" => 1,
        "rectfill" => 1,
      },
      "ps2svg/new_tests/08_stroke_composite.ps" => {
        "settransfer" => 1,
      },
      "ps2svg/new_tests/09_page_device.ps" => {
        "initgraphics" => 1,
        "setpagedevice" => 1,
      },
      "ps2svg/new_tests/10_procedures_dicts.ps" => {
        "=" => 1,
        "mydict" => 1,
      },
      "ps2svg/new_tests/12_full_feature_test.ps" => {
        "rectfill" => 1,
      },
      "ps2svg/prog.ps" => {
        "h" => 2,
        "w" => 2,
        "x" => 1,
        "y" => 1,
      },
    }.each do |path, expected|
      it "pins #{path}" do
        source = read_fixture(path)
        entry = files.find do |file|
          file.fetch("path") == "spec/fixtures/#{path}"
        end
        expect(Digest::SHA256.hexdigest(source)).to eq(entry.fetch("sha256"))

        counts = Eikogram::Postscript.parse(source).unknown_operators
        RSpec.configuration.reporter.message("#{path}: #{counts.sort.to_h}")
        expect(counts).to eq(expected)
      end
    end
  end
end
