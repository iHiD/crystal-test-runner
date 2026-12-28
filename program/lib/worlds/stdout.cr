# Replaces puts, print, printf, p and pp with macros, so each print in main.cr
# also sends @stdout_written on the calls pipe with the line that printed.
# A macro's `__LINE__` default is the line of the call, and a macro takes
# the place of the standard library's method, where a method with the same
# name and an extra argument would lose to it.
#
# The standard library calls these too, so a call from any other file than
# main.cr prints as the standard library's method would.
module Worlds::Stdout
  @@pipe : IO? = nil

  def self.write(line : Int32, text : String) : Nil
    STDOUT.print text
    path = ENV["INTEROP_CALLS"]? || return
    pipe = @@pipe ||= File.open(path, "w").tap(&.sync = true)
    pipe.print "@stdout_written\t#{line}\t#{escape(text)}\n"
  end

  # Prints values as p (or pp, if pretty) does, and gives back what it gives back.
  def self.show(student : Bool, line : Int32, pretty : Bool, value)
    text = String.build { |io| inspect_to(io, value, pretty) }
    student ? write(line, text) : STDOUT.print(text)
    value
  end

  def self.show(student : Bool, line : Int32, pretty : Bool, *values)
    text = String.build { |io| values.each { |value| inspect_to(io, value, pretty) } }
    student ? write(line, text) : STDOUT.print(text)
    values
  end

  private def self.inspect_to(io : IO, value, pretty : Bool) : Nil
    pretty ? PrettyPrint.format(value, io, 79) : value.inspect(io)
    io.puts
  end

  def self.escape(text : String) : String
    text.gsub({'\\' => "\\\\", '\t' => "\\t", '\n' => "\\n", '\r' => "\\r"})
  end
end

macro puts(*objects, __line line = __LINE__, __file file = __FILE__)
  {% if file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
    ::Worlds::Stdout.write({{line}}, String.build { |%io| %io.puts({{objects.splat}}) })
  {% else %}
    STDOUT.puts({{objects.splat}})
  {% end %}
end

macro print(*objects, __line line = __LINE__, __file file = __FILE__)
  {% if file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
    ::Worlds::Stdout.write({{line}}, String.build { |%io| %io.print({{objects.splat}}) })
  {% else %}
    STDOUT.print({{objects.splat}})
  {% end %}
end

macro printf(format_string, *args, __line line = __LINE__, __file file = __FILE__)
  {% if file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
    ::Worlds::Stdout.write({{line}}, String.build { |%io| %io.printf({{format_string}}, {{args.splat}}) })
  {% else %}
    STDOUT.printf({{format_string}}, {{args.splat}})
  {% end %}
end

macro p(*objects, __line line = __LINE__, __file file = __FILE__, **named)
  {% student = file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
  {% if !named.empty? %}
    ::Worlds::Stdout.show({{student}}, {{line}}, false, { {{named.double_splat}} })
  {% elsif objects.empty? %}
    nil
  {% else %}
    ::Worlds::Stdout.show({{student}}, {{line}}, false, {{objects.splat}})
  {% end %}
end

macro pp(*objects, __line line = __LINE__, __file file = __FILE__, **named)
  {% student = file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
  {% if !named.empty? %}
    ::Worlds::Stdout.show({{student}}, {{line}}, true, { {{named.double_splat}} })
  {% elsif objects.empty? %}
    nil
  {% else %}
    ::Worlds::Stdout.show({{student}}, {{line}}, true, {{objects.splat}})
  {% end %}
end
