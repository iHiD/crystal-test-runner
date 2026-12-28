# Sends an exception that nothing rescued on the calls pipe, with each place
# in main.cr on its stack. The standard library still prints its own report
# to stderr afterwards.
module Worlds::Errors
  # A backtrace entry reads `main.cr:5:3 in 'pick'`, or `./main.cr:5:3`
  # in a traced build.
  FRAME = /\A(?:\.\/)?(main\.cr):(\d+):(\d+) in '(.*)'\z/

  def self.report(exception : Exception) : Nil
    path = ENV["INTEROP_CALLS"]? || return
    STDOUT.flush
    frames = (exception.backtrace? || [] of String).compact_map { |entry| FRAME.match(entry) }
    first = frames.first?

    fields = ["@error_raised", "runtime", first.try(&.[2]) || "", exception.class.name, exception.message || ""]
    if first
      fields.push("file", first[1], "start_column", first[3])
    end
    events = [fields]
    frames.each do |frame|
      function = frame[4] == "__crystal_main" ? "" : frame[4]
      events << ["@error_frame_added", frame[2], frame[1], function]
    end

    File.open(path, "w") do |pipe|
      pipe.print events.join { |event| event.map { |field| escape(field) }.join('\t') + "\n" }
    end
  end

  def self.escape(text : String) : String
    text.gsub({'\\' => "\\\\", '\t' => "\\t", '\n' => "\\n", '\r' => "\\r"})
  end
end

at_exit do |_, exception|
  Worlds::Errors.report(exception) if exception
end
