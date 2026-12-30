require "./interop"

# Moves the character one cell forward.
def move(line : Int32 = __LINE__) : Nil
  Interop.exec("move", line)
  nil
end

# Turns the character 90 degrees to its left.
def turn_left(line : Int32 = __LINE__) : Nil
  Interop.exec("turn_left", line)
  nil
end

# Turns the character 90 degrees to its right.
def turn_right(line : Int32 = __LINE__) : Nil
  Interop.exec("turn_right", line)
  nil
end

# Says whether the cell ahead of the character is free.
def can_move?(line : Int32 = __LINE__) : Bool
  Interop.exec("can_move", line) == "true"
end

# Says whether the cell to the character's left is free.
def can_turn_left?(line : Int32 = __LINE__) : Bool
  Interop.exec("can_turn_left", line) == "true"
end

# Says whether the cell to the character's right is free.
def can_turn_right?(line : Int32 = __LINE__) : Bool
  Interop.exec("can_turn_right", line) == "true"
end
