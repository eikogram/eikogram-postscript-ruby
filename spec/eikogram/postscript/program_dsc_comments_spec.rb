# frozen_string_literal: true

require "eikogram/postscript"

RSpec.describe Eikogram::Postscript::Model::Program, "#dsc_comments" do # rubocop:disable RSpec/SpecFilePathFormat -- Keep the task's dedicated spec path.
  let(:source) do
    <<~PS
      %%DocumentNeededResources: font Helvetica
      %%+ font Times-Roman
      %%BeginResource: font EmbeddedFace
      /EmbeddedFace 1 def
      %%EndResource
    PS
  end

  it "preserves resource declarations, continuations and boundaries" do
    program = Eikogram::Postscript::Source.parse(source)
    comments = program.dsc_comments.map { |c| [c.text, c.body_index] }

    expect(comments).to eq([
                             ["%%DocumentNeededResources: font Helvetica", 0],
                             ["%%+ font Times-Roman", 0],
                             ["%%BeginResource: font EmbeddedFace", 0],
                             ["%%EndResource", 3],
                           ])
    # Body comments index their own marker node in the body.
    expect(program.body[3].text).to eq("EndResource")
    expect(program.body.size).to eq(4)
  end
end
