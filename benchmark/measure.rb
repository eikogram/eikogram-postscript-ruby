# frozen_string_literal: true

require "json"
require "open3"

module ParseBenchmark
  module_function

  def measure(source, engine)
    method = rss_method
    command = [RbConfig.ruby, "-I#{__dir__}/../lib", __FILE__, engine.to_s,
               method.to_s]
    Open3.popen2(*command) do |input, output, child|
      input.write(source)
      input.close
      peak = sample_rss(child) if method == :ps
      metrics = read_result(output, child)
      metrics["peak_rss_kb"] = peak if peak
      metrics
    end
  end

  def read_result(output, child)
    result = output.read
    abort("benchmark worker failed: #{child.value}") unless child.value.success?

    JSON.parse(result)
  end

  def rss_method
    return :linux if RUBY_PLATFORM.include?("linux")
    return :unavailable if Gem.win_platform?
    return :ps if ps_available?
    return :darwin if RUBY_PLATFORM.include?("darwin")

    :unavailable
  end

  def ps_available?
    process_rss(Process.pid).positive?
  rescue Errno::EPERM, Errno::EACCES, Errno::ENOENT
    false
  end

  def process_rss(pid)
    IO.popen(["ps", "-o", "rss=", "-p", pid.to_s], &:read).to_i
  end

  def sample_rss(child)
    peak = 0
    loop do
      peak = [peak, process_rss(child.pid)].max
      break if child.join(0.01)
    end
    raise "could not sample peak RSS" if peak.zero?

    peak
  end

  # Sandboxed macOS can deny ps. Darwin's getrusage reports ru_maxrss
  # in bytes after two timeval structs, followed by 13 more longs.
  def darwin_peak
    require "fiddle"

    usage = Fiddle::Pointer.malloc(18 * Fiddle::SIZEOF_LONG, Fiddle::RUBY_FREE)
    getrusage = Fiddle::Function.new(Fiddle::Handle::DEFAULT["getrusage"],
                                     [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
                                     Fiddle::TYPE_INT)
    abort("getrusage failed") unless getrusage.call(0, usage).zero?
    usage.to_s(usage.size).unpack("l!*").fetch(4) / 1024
  end

  def monotonic_time
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def run(source, engine)
    Eikogram::Ps.parse(source, engine: engine) # warm up
    reps = source.bytesize < 50_000 ? 10 : 1
    timed(reps) { Eikogram::Ps.parse(source, engine: engine) }
  rescue Eikogram::Ps::ParseError => e
    { error: e.class.name }
  end

  def timed(reps, &)
    before = GC.stat(:total_allocated_objects)
    start = monotonic_time
    reps.times(&)
    seconds = monotonic_time - start
    allocated = GC.stat(:total_allocated_objects) - before
    { time_ms: seconds * 1000 / reps, allocated_objects: allocated / reps }
  end
end

if $PROGRAM_NAME == __FILE__
  require "eikogram/ps"

  metrics = ParseBenchmark.run($stdin.read, ARGV.fetch(0).to_sym)
  case ARGV.fetch(1)
  when "linux"
    peak = File.read("/proc/self/status")[/^VmHWM:\s+(\d+)/, 1]
    metrics[:peak_rss_kb] = Integer(peak)
  when "darwin"
    metrics[:peak_rss_kb] = ParseBenchmark.darwin_peak
  when "unavailable"
    metrics[:error] ||= "peak RSS unavailable"
  end
  puts JSON.generate(metrics)
end
