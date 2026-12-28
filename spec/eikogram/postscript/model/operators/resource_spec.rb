# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Postscript::Model::Operators::Resource do
  let(:stack) { Eikogram::Postscript::Source::OperandStack.new }

  {
    Findresource: [%i[key category], 1],
    Defineresource: [%i[key instance category], 1],
    Undefineresource: [%i[key category], 0],
    Resourcestatus: [%i[key category], 3],
    Resourceforall: [%i[template procedure scratch category], 0],
  }.each do |name, (fields, produces)|
    it "models the operands and stack effect of #{name.downcase}" do
      klass = described_class.const_get(name)
      stack.push(:previous)
      fields.each { |field| stack.push(field) }
      op = klass.from_operands(stack)

      expect(op.keyword).to eq(name.downcase.to_s)
      expect(op).to have_attributes(fields.to_h { |field| [field, field] })
      expect([klass.consumes, klass.produces]).to eq([fields.length, produces])
      expect(stack.to_a).to eq([:previous])
    end
  end

  it "exposes the literal key and category of a parsed font lookup" do
    op = Eikogram::Postscript.parse("/Foo /Font findresource").body.last
    expect(op).to be_a(described_class::Findresource)
    expect(op.key.value).to eq("Foo")
    expect(op.category.value).to eq("Font")
  end
end
