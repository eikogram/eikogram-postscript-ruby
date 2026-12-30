# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "json_schemer", group: :test

# Optional native engine (Source.parse(source, engine: :native)); not a
# dependency of the gem. parsanol needs Ruby >= 3.2.
# Test with at least the vendored grammar's compiler version. Older
# releases such as 1.3.97 reject its checksum before parsing any input.
gem "parsanol", ">= 1.5.15", install_if: -> { RUBY_VERSION >= "3.2" }
gem "rake"
gem "rspec"
gem "rubocop"
gem "rubocop-performance"
gem "rubocop-rake"
gem "rubocop-rspec"
