import Quat
import Vec3

## A rotation as degrees about `x`, `y` and `z`, for a person to read or type.
## The turn about `z` comes first, then the one about `x`, then the one about
## `y`, so a house that turns on the ground has only a `y`. The other modules
## of this package take radians.
Degrees := [].{

	## The degrees of `rot`. `x` is from -90 to 90, and `y` and `z` are from
	## above -180 to 180. At an `x` of 90 or -90, `z` is 0. The result is the
	## roundest one that gives the same rotation. The search for it is slow, so
	## do not call this for many Nodes in each step.
	from_quat : Quat.Quat -> Vec3.Vec3
	from_quat = |rot| {
		unit = normalize(rot)
		exact = angles(unit)
		# Near x = 90 the F32 quaternion holds y and z only to a hundredth of a
		# degree. So take the roundest degrees that give the same quaternion.
		tried = [0.0, 1.0, 2.0, 3.0].join_map(
			|yz| [0.0, 1.0, 2.0, 3.0].map(|x| { x: round({ angle: exact.x, places: x }), y: round({ angle: exact.y, places: yz }), z: round({ angle: exact.z, places: yz }) }),
		)
		found = tried.find_first(|degrees| is_same_turn(compose(degrees), unit)) ?? exact
		narrow({ x: found.x, y: wrap(found.y), z: wrap(found.z) })
	}

	## The rotation that `degrees` gives, as a unit quaternion.
	to_quat : Vec3.Vec3 -> Quat.Quat
	to_quat = |{ x, y, z }| {
		turn = compose({ x: x.to_f64(), y: y.to_f64(), z: z.to_f64() })
		{ x: turn.x.to_f32_wrap(), y: turn.y.to_f32_wrap(), z: turn.z.to_f32_wrap(), w: turn.w.to_f32_wrap() }
	}
}

Angles : { x : F64, y : F64, z : F64 }

Turn : { x : F64, y : F64, z : F64, w : F64 }

radian : F64
radian = 57.29577951308232

compose : Angles -> Turn
compose = |{ x, y, z }| {
	sin = |angle| (angle / radian / 2.0).sin()
	cos = |angle| (angle / radian / 2.0).cos()
	{
		x: cos(y) * sin(x) * cos(z) + sin(y) * cos(x) * sin(z),
		y: sin(y) * cos(x) * cos(z) - cos(y) * sin(x) * sin(z),
		z: cos(y) * cos(x) * sin(z) - sin(y) * sin(x) * cos(z),
		w: cos(y) * cos(x) * cos(z) + sin(y) * sin(x) * sin(z),
	}
}

# The sum and the difference of y and z come from separate parts of the
# quaternion. An arc sine of x would lose half of its digits near 90 degrees.
angles : Turn -> Angles
angles = |{ x, y, z, w }| {
	high = (w + x).pow(2.0) + (y - z).pow(2.0)
	low = (w - x).pow(2.0) + (y + z).pow(2.0)
	sum = F64.atan2({ x: w - x, y: y + z }) * radian
	difference = F64.atan2({ x: w + x, y: y - z }) * radian
	# At 90 and -90 only one of the two is left, and z becomes 0.
	(plus, minus) = if (low < at_pole) (difference, difference) else if (high < at_pole) (sum, sum) else (sum, difference)
	{
		x: 2.0 * F64.atan2({ x: low.sqrt(), y: high.sqrt() }) * radian - 90.0,
		y: plus + minus,
		z: plus - minus,
	}
}

at_pole : F64
at_pole = 1.0e-12

normalize : Quat.Quat -> Turn
normalize = |rot| {
	wide = { x: rot.x.to_f64(), y: rot.y.to_f64(), z: rot.z.to_f64(), w: rot.w.to_f64() }
	length = (wide.x * wide.x + wide.y * wide.y + wide.z * wide.z + wide.w * wide.w).sqrt()
	if (length == 0.0) { x: 0.0, y: 0.0, z: 0.0, w: 1.0 } else { x: wide.x / length, y: wide.y / length, z: wide.z / length, w: wide.w / length }
}

# A quaternion and its negative are one turn. The limit is the rounding of an F32.
is_same_turn : Turn, Turn -> Bool
is_same_turn = |a, b| {
	is_near = |sign| [a.x - sign * b.x, a.y - sign * b.y, a.z - sign * b.z, a.w - sign * b.w].all(|gap| gap.abs() < 0.0000001)
	is_near(1.0) or is_near(-1.0)
}

round : { angle : F64, places : F64 } -> F64
round = |{ angle, places }| {
	unit = (10.0.F64).pow(places)
	(angle * unit + 0.5).div_floor_by(1.0) / unit
}

# From above -180 up to 180.
wrap : F64 -> F64
wrap = |angle| if (angle > 180.0) wrap(angle - 360.0) else if (angle <= -180.0) wrap(angle + 360.0) else angle

narrow : Angles -> Vec3.Vec3
narrow = |{ x, y, z }| { x: x.to_f32_wrap(), y: y.to_f32_wrap(), z: z.to_f32_wrap() }

## The y turn is the one that the engine uses, and x comes before y.
expect {
	is_near = |a, b| Vec3.length(Vec3.sub(a, b)) < 0.00001
	turned = |vector, degrees| Quat.rotate(vector, Degrees.to_quat(degrees))
	up = { x: 0.0, y: 1.0, z: 0.0 }
	ahead = { x: 0.0, y: 0.0, z: 1.0 }
	right = { x: 1.0, y: 0.0, z: 0.0 }
	[
		is_near(turned(ahead, { x: 0.0, y: 90.0, z: 0.0 }), right),
		is_near(turned(up, { x: 90.0, y: 0.0, z: 0.0 }), ahead),
		is_near(turned(up, { x: 90.0, y: 90.0, z: 0.0 }), right),
		is_near(turned(right, { x: 90.0, y: 0.0, z: 90.0 }), ahead),
	] == [True, True, True, True]
}

## Degrees come back the same from the quaternion, also near 90 and 180.
expect {
	broken = [
		{ x: 0.0, y: 0.0, z: 0.0 },
		{ x: 0.0, y: 90.0, z: 0.0 },
		{ x: 0.0, y: 89.999, z: 0.0 },
		{ x: 0.0, y: 180.0, z: 0.0 },
		{ x: 0.0, y: 179.999, z: 0.0 },
		{ x: 0.0, y: -179.999, z: 0.0 },
		{ x: 0.0, y: 0.0, z: 180.0 },
		{ x: 90.0, y: 0.0, z: 0.0 },
		{ x: -90.0, y: 0.0, z: 0.0 },
		{ x: 90.0, y: 30.0, z: 0.0 },
		{ x: -90.0, y: -135.0, z: 0.0 },
		{ x: 89.9, y: 30.5, z: 20.0 },
		{ x: 89.999, y: 30.0, z: 0.0 },
		{ x: -89.99, y: 180.0, z: 45.0 },
		{ x: -89.999, y: 179.999, z: 0.0 },
		{ x: 12.345, y: -67.891, z: 170.001 },
		{ x: 45.0, y: 180.0, z: 180.0 },
	].keep_if(|degrees| Degrees.from_quat(Degrees.to_quat(degrees)) != degrees)
	broken == []
}

## At x = 90 the turns about y and z are one, so z comes back as 0. Past 90, x comes back below it.
expect {
	back = [{ x: 90.0, y: 30.0, z: 20.0 }, { x: -90.0, y: 30.0, z: 20.0 }, { x: 120.0, y: 0.0, z: 0.0 }, { x: 0.0, y: 270.0, z: 0.0 }].map(|degrees| Degrees.from_quat(Degrees.to_quat(degrees)))
	back == [{ x: 90.0, y: 10.0, z: 0.0 }, { x: -90.0, y: 50.0, z: 0.0 }, { x: 60.0, y: 180.0, z: 180.0 }, { x: 0.0, y: -90.0, z: 0.0 }]
}

## A quaternion that no round degrees give shows its own angles. A zero one is no turn.
expect {
	third = Degrees.from_quat({ x: 0.0, y: 0.17101008, z: 0.0, w: 0.98526907 })
	((third.y - 19.693109).abs() < 0.0001, Degrees.from_quat({ x: 0.0, y: 0.0, z: 0.0, w: 0.0 })) == (True, Vec3.zero)
}
