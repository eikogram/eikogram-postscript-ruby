# frozen_string_literal: true

require "yaml"

# rubocop:disable-next RSpec/DescribeClass
RSpec.describe "data/operator_overrides.yml" do
  let(:path) do
    File.expand_path("../../data/operator_overrides.yml", __dir__)
  end
  let(:data) { YAML.safe_load_file(path) }
  let(:operators) { data.fetch("operators") }

  let(:level_two_names) do
    %w[
      << >> arct colorimage cshow currentblackgeneration currentcacheparams
      currentcmykcolor currentcolor currentcolorrendering currentcolorscreen
      currentcolorspace currentcolortransfer currentdevparams currentglobal
      currentgstate currenthalftone currentobjectformat currentoverprint
      currentpacking currentpagedevice currentshared currentstrokeadjust
      currentsystemparams currentundercolorremoval currentuserparams
      defineresource defineuserobject deletefile execform execuserobject
      filenameforall fileposition filter findencoding findresource gcheck
      globaldict GlobalFontDirectory glyphshow gstate ineofill infill instroke
      inueofill inufill inustroke ISOLatin1Encoding languagelevel makepattern
      packedarray printobject product realtime rectclip rectfill rectstroke
      renamefile resourceforall resourcestatus revision rootfont scheck
      selectfont serialnumber setbbox setblackgeneration setcachedevice2
      setcacheparams setcmykcolor setcolor setcolorrendering setcolorscreen
      setcolorspace setcolortransfer setdevparams setfileposition setglobal
      setgstate sethalftone setobjectformat setoverprint setpacking
      setpagedevice setpattern setshared setstrokeadjust setsystemparams
      setucacheparams setundercolorremoval setuserparams setvmthreshold
      shareddict SharedFontDirectory startjob uappend ucache ucachestatus
      ueofill ufill undef undefinefont undefineresource undefineuserobject
      upath UserObjects ustroke ustrokepath vmreclaim writeobject xshow xyshow
      yshow
    ]
  end

  it "has a top-level operators hash" do
    expect(data).to include("operators" => be_a(Hash))
  end

  it "contains exactly 231 operators" do
    expect(operators.size).to eq(231)
  end

  it "sorts operator names alphabetically" do
    expect(operators.keys).to eq(operators.keys.sort)
  end

  it "gives every operator an integer level from 1 to 3" do
    expect(operators.values).to all(
      include("level" => be_an(Integer).and(be_between(1, 3))),
    )
  end

  it "gives every operator a non-empty reason" do
    expect(operators.values).to all(
      include("reason" => be_a(String).and(satisfy { |s| !s.empty? })),
    )
  end

  it "cites the matching PLRM language level in every reason" do
    expect(operators.values).to all(satisfy do |entry|
      citation = /PLRM 3rd ed\.: LanguageLevel #{entry.fetch('level')}\b/
      entry.fetch("reason").match?(citation)
    end)
  end

  it "uses non-empty arrays of non-empty strings for categories" do
    entries = operators.values.select { |entry| entry.key?("categories") }
    expect(entries.map { |entry| entry["categories"] }).to all(
      be_an(Array).and(satisfy { |a| !a.empty? }).and(
        all(be_a(String).and(satisfy { |s| !s.empty? })),
      ),
    )
  end

  it "gives new additions to the Guide a category" do
    guide_path = File.expand_path("../../data/guide_operators.yml", __dir__)
    guide = YAML.safe_load_file(guide_path).fetch("operators")
    additions = operators.reject { |name, _entry| guide.key?(name) }
    # These pre-existing overrides deliberately retain the Guide's VM gap.
    additions = additions.except("currentglobal", "setglobal")

    expect(additions.values).to all(include("categories" => be_an(Array)))
  end

  it "covers Level 1 operators and predefined names from PLRM section 8.1" do
    names = %w[
      $error = == FontDirectory StandardEncoding [ ] bind bytesavailable
      cachestatus cleardictstack closefile countexecstack currentfile
      currentflat currentscreen currenttransfer cvrs echo eexec erasepage
      errordict execstack executeonly executive file flattenpath flush
      flushfile image imagemask initclip initgraphics noaccess null pathbbox
      pathforall print prompt pstack read readhexstring readline readonly
      readstring resetfile restore reversepath run save setcachedevice
      setcachelimit setcharwidth setflat setscreen settransfer stack start
      status statusdict systemdict userdict usertime version vmstatus write
      writehexstring writestring
    ]

    vocabulary = Eikogram::Postscript::Model::Vocabulary
    expect(names.map { |name| vocabulary.level(name) }).to all(eq(1))
  end

  it "covers the PLRM Appendix A.2 Level 2 vocabulary" do
    # Use the spellings in section 8.2, correcting Appendix A.2's
    # "setcolortranfer" and "UserObject" typos.
    expect(level_two_names.map do |name|
      Eikogram::Postscript::Model::Vocabulary.level(name)
    end)
      .to all(eq(2))
  end

  it "covers the PLRM Appendix A.1 Level 3 systemdict and ProcSet operators" do
    names = %w[
      cliprestore clipsave composefont currentsmoothness findcolorrendering
      setsmoothness shfill addglyph removeall removeglyphs beginbfchar
      endbfchar beginbfrange endbfrange begincidchar endcidchar begincidrange
      endcidrange begincmap endcmap begincodespacerange endcodespacerange
      beginnotdefchar endnotdefchar beginnotdefrange endnotdefrange
      beginrearrangedfont endrearrangedfont beginusematrix endusematrix
      StartData usecmap usefont GetHalftoneName GetPageDeviceName
      GetSubstituteCRD currenttrapparams settrapparams settrapzone
    ]

    expect(names.map { |name| operators.fetch(name).fetch("level") })
      .to all(eq(3))
  end

  it "allows only categories, level, and reason keys" do
    expect(operators.values.map(&:keys)).to all(
      contain_exactly("level", "reason").or(
        contain_exactly("categories", "level", "reason"),
      ),
    )
  end

  it "has no duplicate operator names in the raw YAML" do
    section = File.read(path).split(/^operators:\s*$/, 2).last
    names = section.scan(/^  (?:!!str )?"?([^"\s]+)"?:\s*$/).flatten
    expect(names.uniq.size).to eq(names.size)
  end
end
