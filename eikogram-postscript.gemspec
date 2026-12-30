# frozen_string_literal: true

require_relative "lib/eikogram/postscript/version"

Gem::Specification.new do |spec|
  spec.name = "eikogram-postscript"
  spec.version = Eikogram::Postscript::VERSION
  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "Pure Ruby PostScript (PS) / EPS parser, domain model, and serializer"
  spec.description = <<~HEREDOC
    Eikogram::Postscript is a pure-Ruby PostScript (PS) / EPS parser, typed
    domain model, and serializer. It is the lower layer of the
    postsvg converter and is independently reusable for any tool
    that needs to read, write, or transform PostScript source.
  HEREDOC

  spec.homepage = "https://github.com/eikogram/eikogram-postscript-ruby"
  spec.license = "BSD-3-Clause"
  spec.required_ruby_version = ">= 3.0.0"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = "https://github.com/eikogram/eikogram-postscript-ruby"
  spec.metadata["changelog_uri"] = "https://github.com/eikogram/eikogram-postscript-ruby/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "https://github.com/eikogram/eikogram-postscript-ruby/issues"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir.chdir(__dir__) do
    `git ls-files -z`.split("\x0").reject do |f|
      (f == __FILE__) || f.match(%r{\A(?:(?:benchmark|bin|rakelib|script|test|spec|features)/|\.(?:git|travis|circleci)|appveyor)})
    end
  end
  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "lens_core", "~> 0.1"
  spec.add_dependency "thor"
end
