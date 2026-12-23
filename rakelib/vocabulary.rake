# frozen_string_literal: true

namespace :vocabulary do
  desc "Generate docs/operators.adoc and data/coverage.yml"
  task doc: :coverage do
    require_relative "../script/operator_inventory"
    OperatorInventory.write
    puts "Wrote #{OperatorInventory::DOC}"
  end

  desc "Generate data/coverage.yml (operator counters per gem version)"
  task :coverage do
    require_relative "../script/operator_inventory"
    OperatorInventory.write_coverage
    puts "Wrote #{OperatorInventory::COVERAGE_DATA}"
  end
end
