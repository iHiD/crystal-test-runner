module Interop
  @@calls : File = File.open(ENV["INTEROP_CALLS"], "w")
  @@replies : File = File.open(ENV["INTEROP_REPLIES"], "r")

  def self.exec(name : String, line : Int32, *args) : String
    @@calls.puts({name, line, *args}.join('\t'))
    @@calls.flush

    status, _, value = (@@replies.gets || "").partition('\t')
    stop(0) if status == "done"
    stop(1) unless status == "ok"
    value
  end

  # Process.exit raises nothing, so the student's code can't rescue it.
  private def self.stop(code : Int32) : NoReturn
    STDOUT.flush
    Process.exit(code)
  end

  exec("program_started", 0)
end
