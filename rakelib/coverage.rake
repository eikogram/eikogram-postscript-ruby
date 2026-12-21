# frozen_string_literal: true

namespace :coverage do
  desc "Write data/coverage.yml with the operator coverage counters"
  task :write do
    require_relative "../lib/eikogram/postscript"
    path = File.expand_path("../data/coverage.yml", __dir__)
    File.write(path, Eikogram::Postscript::Coverage.to_yaml)
    puts "Wrote #{path}"
  end
end
