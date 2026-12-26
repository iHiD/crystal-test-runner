calls = File.open(ENV.fetch("WARM_UP_FILE", "/dev/null"), "w")
replies = File.open("/dev/null", "r")
calls.puts({"name", 1, true, "text"}.join('\t'))
calls.flush
status, _, value = (replies.gets || "ok\t1").partition('\t')
numbers = [1, 2, 3].map { |number| number * value.to_i }
words = {"one" => 1, "two" => 2}
3.times { |index| puts "#{status} #{index} #{numbers.sum} #{words.keys.join(", ")}" }
STDOUT.flush
exit 0 if numbers.empty?
