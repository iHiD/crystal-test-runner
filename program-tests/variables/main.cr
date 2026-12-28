require "./maze"

def steps_to_wall
  steps = 0
  while can_move?
    move
    steps += 1
  end
  steps
end

walked = steps_to_wall
turns = [] of String
turns << "left"
turn_left
