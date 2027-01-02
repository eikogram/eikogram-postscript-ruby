# frozen_string_literal: true

RSpec.describe "Parse scaling" do # rubocop:disable RSpec/DescribeClass
  def allocations(source)
    before = GC.stat(:total_allocated_objects)
    Eikogram::Ps.parse(source, engine: :ruby)
    GC.stat(:total_allocated_objects) - before
  end

  # Allow 25% over linear growth. Quadratic growth would be 16x.
  def expect_linear_growth(small, large)
    Eikogram::Ps.parse(small, engine: :ruby) # warm up autoloads
    baseline = allocations(small)
    expect(allocations(large)).to be <= baseline * 5
  end

  it "allocates roughly linearly as a path grows fourfold" do
    path = "1 1 lineto\n" * 1_000
    expect_linear_growth("0 0 moveto\n#{path}", "0 0 moveto\n#{path * 4}")
  end

  it "allocates roughly linearly for four times as many images" do
    image = "#{read_fixture('ps2svg/img.ps')}\n"
    expect_linear_growth(image * 2, image * 8)
  end
end
