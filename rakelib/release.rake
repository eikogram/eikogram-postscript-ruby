# frozen_string_literal: true

require_relative "../script/release_check"

namespace :release do
  desc "Regenerate every artifact stamped with the gem version"
  task prepare: "vocabulary:doc"

  desc "Fail when a version-stamped artifact lags version.rb"
  task :check do
    violations = ReleaseCheck.violations
    abort violations.join("\n") unless violations.empty?

    puts "release:check: generated artifacts match " \
         "Eikogram::Postscript::VERSION #{Eikogram::Postscript::VERSION}"
  end
end
