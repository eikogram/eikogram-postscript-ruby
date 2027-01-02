# frozen_string_literal: true

require "digest"
require "yaml"
$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "eikogram/ps"

module SerializationHashes
  FIXTURES = File.expand_path("../spec/fixtures", __dir__)
  MANIFEST = File.join(FIXTURES, "serialization_hashes.yml")
  FORMATS = %w[ps eps].freeze

  def self.generate
    Dir.glob("**/*.{ps,eps}", base: FIXTURES).to_h do |path|
      program = Eikogram::Ps.parse(File.binread(File.join(FIXTURES, path)))
      hashes = FORMATS.to_h do |format|
        eps = format == "eps"
        bytes = Eikogram::Ps.serialize(program, eps: eps, canonical: true)
        yield path, format, program, bytes if block_given?
        [format, Digest::SHA256.hexdigest(bytes)]
      end
      [path, hashes]
    end
  end
end

if $PROGRAM_NAME == __FILE__
  manifest = YAML.dump(SerializationHashes.generate)
  case ARGV
  when [] then $stdout.binmode.write(manifest)
  when ["--write"] then File.binwrite(SerializationHashes::MANIFEST, manifest)
  else abort "Usage: ruby script/serialization_hashes.rb [--write]"
  end
end
