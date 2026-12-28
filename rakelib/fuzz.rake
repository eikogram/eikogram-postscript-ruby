# frozen_string_literal: true

desc "Exercise the PostScript parser with reproducible inputs (SEED and COUNT)"
RSpec::Core::RakeTask.new(:fuzz) do |task|
  task.pattern = "spec/eikogram/postscript/fuzz/parse_fuzz_spec.rb"
end
