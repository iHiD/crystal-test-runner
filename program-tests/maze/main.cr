require "./maze"

def walk
  while can_move?
    move
  end
end

puts "Starting"
walk
turn_left
puts "Finished"
