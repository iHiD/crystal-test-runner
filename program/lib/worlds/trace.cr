# The line tracer that program/instrument.cr inserts calls to. The traced
# program sends its events on the calls pipe, beside the world's calls.
module Worlds
  # After this many lines, the program sends @lines_stopped and runs on untraced.
  LINE_LIMIT = 10_000
  # Values longer than this are cut short.
  VALUE_LIMIT = 200

  @@lines = 0
  @@stopped = false
  @@trace_pipe : IO? = nil

  def self.line(number : Int32) : Nil
    return if @@stopped
    @@lines += 1
    if @@lines > LINE_LIMIT
      @@stopped = true
      send_trace "@lines_stopped\t#{number}"
    else
      send_trace "@line_started\t#{number}"
    end
  end

  def self.assigned(line : Int32, name : String, value : T) : T forall T
    send_trace "@variable_changed\t#{line}\t#{name}\t#{escape(format(value))}" unless @@stopped
    value
  end

  # Reports each variable set by `a, b = ...`.
  def self.assigned_all(line : Int32, names : Tuple, result : T, values : Tuple) : T forall T
    unless @@stopped
      names.each_with_index do |name, index|
        send_trace "@variable_changed\t#{line}\t#{name}\t#{escape(format(values[index]))}"
      end
    end
    result
  end

  # The value of a variable before a statement that may change it through a method.
  def self.snapshot(value) : String?
    format(value) unless @@stopped
  end

  def self.touched(line : Int32, name : String, before : String?, result : T, value) : T forall T
    if before && !@@stopped && (after = format(value)) != before
      send_trace "@variable_changed\t#{line}\t#{name}\t#{escape(after)}"
    end
    result
  end

  def self.format(value) : String
    text = value.is_a?(Proc) ? "#<Proc>" : value.inspect
    text.size > VALUE_LIMIT ? "#{text[0, VALUE_LIMIT]}..." : text
  end

  def self.escape(text : String) : String
    text.gsub({'\\' => "\\\\", '\t' => "\\t", '\n' => "\\n", '\r' => "\\r"})
  end

  # Each event is one write, so events stay whole between the world's calls.
  private def self.send_trace(event : String) : Nil
    pipe = @@trace_pipe ||= begin
      path = ENV["INTEROP_CALLS"]?
      if path
        File.open(path, "w").tap(&.sync = true)
      else
        File.open(File::NULL, "w")
      end
    end
    pipe.print "#{event}\n"
  end
end
