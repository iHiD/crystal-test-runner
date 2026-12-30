# Replaces puts, print, printf, p and pp with macros, so each print in main.cr
# also sends @stdout_written on the calls pipe with the line that printed.
# A macro's `__LINE__` default is the line of the call, and a macro takes
# the place of the standard library's method, where a method with the same
# name and an extra argument would lose to it.
#
# The standard library calls these too, so a call from any other file than
# main.cr prints as the standard library's method would.
#
# The macros pass their arguments on to methods and use no fresh variables
# (`%name`). Each fresh variable takes the next number from a counter that
# the compiler also uses for the standard library's code, so a program with
# more prints would rename variables all through the standard library. Then
# none of the object files that bin/warm-up.sh saved would match, and every
# build would take about 0.6 s longer.
module Worlds::Stdout
  @@pipe : IO? = nil

  def self.write(line : Int32, text : String) : Nil
    STDOUT.print text
    path = ENV["INTEROP_CALLS"]? || return
    pipe = @@pipe ||= File.open(path, "w").tap(&.sync = true)
    pipe.print "@stdout_written\t#{line}\t#{escape(text)}\n"
  end

  def self.puts(line : Int32, *objects) : Nil
    write(line, String.build { |io| io.puts(*objects) })
  end

  def self.print(line : Int32, *objects) : Nil
    write(line, String.build { |io| io.print(*objects) })
  end

  def self.printf(line : Int32, format_string, *args) : Nil
    write(line, String.build { |io| io.printf(format_string, *args) })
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
    ::Worlds::Stdout.puts({{line}}{% for object in objects %}, {{object}}{% end %})
  {% else %}
    STDOUT.puts({{objects.splat}})
  {% end %}
end

macro print(*objects, __line line = __LINE__, __file file = __FILE__)
  {% if file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
    ::Worlds::Stdout.print({{line}}{% for object in objects %}, {{object}}{% end %})
  {% else %}
    STDOUT.print({{objects.splat}})
  {% end %}
end

macro printf(format_string, *args, __line line = __LINE__, __file file = __FILE__)
  {% if file == "main.cr" || (file.ends_with?("/main.cr") && !file.includes?("/src/crystal/")) %}
    ::Worlds::Stdout.printf({{line}}, {{format_string}}{% for arg in args %}, {{arg}}{% end %})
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
