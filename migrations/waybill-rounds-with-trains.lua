-- Only for maps of test packages before the first release: trains now have a queue of their own, and the places
-- to wait are listed in another way. Both are made new in the next round.
storage.round = { queue = {}, trains = {}, tick = 0 }
storage.places = { fuel = {}, depot = {} }
