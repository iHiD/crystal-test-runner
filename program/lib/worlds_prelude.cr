# The compiler reads this in place of the standard prelude (--prelude worlds_prelude),
# so the files in worlds/ are part of every program the runner builds.
require "prelude"
require "./worlds/*"
