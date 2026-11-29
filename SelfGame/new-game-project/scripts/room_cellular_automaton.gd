extends RefCounted


static func generate(
	dimensions: Vector2i,
	fill_probability: float,
	iterations: int,
	rng: RandomNumberGenerator
) -> PackedByteArray:
	var cells := PackedByteArray()
	cells.resize(dimensions.x * dimensions.y)
	if fill_probability >= 1.0:
		cells.fill(1)
	elif fill_probability > 0.0:
		for index in range(cells.size()):
			cells[index] = int(rng.randf() < fill_probability)

	for iteration in range(iterations):
		cells = _step(cells, dimensions)
	return cells


static func _step(previous: PackedByteArray, dimensions: Vector2i) -> PackedByteArray:
	var next := PackedByteArray()
	next.resize(previous.size())
	for y in range(dimensions.y):
		for x in range(dimensions.x):
			var occupied_neighbors := 0
			for neighbor_y in range(maxi(0, y - 1), mini(dimensions.y, y + 2)):
				for neighbor_x in range(maxi(0, x - 1), mini(dimensions.x, x + 2)):
					if neighbor_x != x or neighbor_y != y:
						occupied_neighbors += previous[neighbor_y * dimensions.x + neighbor_x]

			# B5678/S45678 with empty cells outside the grid.
			var index := y * dimensions.x + x
			next[index] = int(
				occupied_neighbors >= 5 or (occupied_neighbors == 4 and previous[index] == 1)
			)
	return next
