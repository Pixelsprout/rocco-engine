app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	roc: "0.1.0",
}
import pf.Path
import pf.Stdout

main! = |_args| {
	root = Path.utf8("examples/forest/assets")
	for dir in ["heightfields", "images", "meshes/ground", "scatters", "prefabs"] {
		root.join(dir).create_all!()?
	}
	samples = range(257).join_map(|z| range(257).map(|x| sample(x, z)))
	pixels = samples.join_map(|v| [(v // 256 % 256).to_u8_wrap(), (v % 256 % 256).to_u8_wrap()])
	root.join("heightfields/forest.png").write_bytes!(png(257, 257, 16, 0, pixels))?
	root.join("heightfields/forest.json").write_utf8!("{\"cell\":8,\"scale\":0.01,\"origin\":[-1024,0,-1024]}\n")?
	colour = List.join(List.repeat([255, 255, 255], 256 * 256))
	root.join("images/forest_ground.png").write_bytes!(png(256, 256, 8, 2, colour))?
	var $nodes = []
	for row in range(16) {
		for column in range(16) {
			name = "${(column - 8).to_str()}_${(row - 8).to_str()}"
			root.join("meshes/ground/${name}.glb").write_bytes!(ground(column, row))?
			id = (row * 16 + column + 1).to_str()
			$nodes = $nodes.append("{\"id\":\"${Str.repeat("0", 16 - id.count_utf8_bytes())}${id}\",\"name\":\"Ground ${name}\",\"pos\":[${(column * 128 - 960).to_str()},0,${(row * 128 - 960).to_str()}],\"draw\":{\"mesh\":\"mesh/ground/${name}\",\"tint\":[0.294,0.357,0.192]}}")
		}
	}
	world =
		\\{"rocco_prefab":1,"chunks":{"size":128,"heightfield":"heightfield/forest"},"far_ground":{"cell":8,"image":"image/forest_ground","tint":[0.294,0.357,0.192],"roughness":0.9},"nodes":[${Str.join_with($nodes, ",")},{"id":"000000000000ffff","name":"Trees","scatter":{"scatter":"scatter/forest"}}]}
	root.join("prefabs/forest.json").write_utf8!(world)?
	var $seed = 73129
	var $species = []
	for species in ["ash", "aspen", "oak", "pine"] {
		var $points = []
		for _ in range(25000) {
			$seed = next($seed)
			x = $seed % 2000000
			$seed = next($seed)
			z = $seed % 2000000
			$seed = next($seed)
			yaw = ($seed % 628319).to_f64() / 100000.0
			$seed = next($seed)
			scale = 0.8 + ($seed % 400001).to_f64() / 1000000.0
			px = x.to_f64() / 1000.0 - 1000.0
			pz = z.to_f64() / 1000.0 - 1000.0
			y = height(px, pz)
			$points = $points.append("[${px.to_str()},${y.to_str()},${pz.to_str()},${yaw.to_str()},${scale.to_str()}]")
		}
		$species = $species.append("{\"mesh\":\"lod/trees/${species}\",\"points\":[${Str.join_with($points, ",")}]} ")
	}
	root.join("scatters/forest.json").write_utf8!("{\"meshes\":[${Str.join_with($species, ",")}]}\n")?
	Stdout.line!("Wrote 256 ground meshes and 100000 trees.")?
	Ok({})
}

next : U64 -> U64
next = |seed| (seed * 48271) % 2147483647

sample : I64, I64 -> U64
sample = |x, z| {
	xf = x.to_f64() * 0.02454369260617026
	zf = z.to_f64() * 0.02454369260617026
	(1000.0 + 450.0 * xf.sin() * zf.cos() + 200.0 * (xf * 2.0).cos()).floor_to_u64_try() ?? crash "sample outside unsigned range"
}

height : F64, F64 -> F64
height = |x, z| {
	gx = (x + 1024.0) / 8.0
	gz = (z + 1024.0) / 8.0
	ix = (gx.floor_to_u64_try() ?? crash "x outside grid").to_i64_wrap()
	iz = (gz.floor_to_u64_try() ?? crash "z outside grid").to_i64_wrap()
	fx = gx - ix.to_f64()
	fz = gz - iz.to_f64()
	a = sample(ix, iz).to_f64()
	b = sample(ix + 1, iz).to_f64()
	c = sample(ix, iz + 1).to_f64()
	d = sample(ix + 1, iz + 1).to_f64()
	((a * (1.0 - fx) + b * fx) * (1.0 - fz) + (c * (1.0 - fx) + d * fx) * fz) * 0.01
}

le : U64 -> List(U8)
le = |v| [(v % 256).to_u8_wrap(), (v // 256 % 256).to_u8_wrap(), (v // 65536 % 256).to_u8_wrap(), (v // 16777216 % 256).to_u8_wrap()]

be = |v| [(v // 16777216 % 256).to_u8_wrap(), (v // 65536 % 256).to_u8_wrap(), (v // 256 % 256).to_u8_wrap(), (v % 256).to_u8_wrap()]

float : F64 -> List(U8)
float = |value| le(value.to_f32_wrap().to_bits().to_u64())

ground = |column, row| {
	positions = range(17).join_map(|z| range(17).join_map(|x| List.join([float((x * 8 - 64).to_f64()), float(sample(column * 16 + x, row * 16 + z).to_f64() * 0.01), float((z * 8 - 64).to_f64())])))
	normals = range(17).join_map(
		|z| range(17).join_map(
			|x| {
				gx = column * 16 + x
				gz = row * 16 + z
				nx = (sample(gx - 1, gz).to_f64() - sample(gx + 1, gz).to_f64()) * 0.01
				nz = (sample(gx, gz - 1).to_f64() - sample(gx, gz + 1).to_f64()) * 0.01
				length = (nx * nx + 256.0 + nz * nz).sqrt()
				List.join([float(nx / length), float(16.0 / length), float(nz / length)])
			},
		),
	)
	indices = range(16).join_map(
		|z| range(16).join_map(
			|x| {
				a = (z * 17 + x).to_u64_wrap()
				[a, a + 17, a + 1, a + 1, a + 17, a + 18].join_map(|i| [(i % 256).to_u8_wrap(), (i // 256 % 256).to_u8_wrap()])
			},
		),
	)
	bin = List.join([positions, normals, indices])
	json =
		\\{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1},"indices":2,"material":0}]}],"materials":[{"pbrMetallicRoughness":{"baseColorFactor":[1,1,1,1],"roughnessFactor":0.9,"metallicFactor":0}}],"buffers":[{"byteLength":10008}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":3468},{"buffer":0,"byteOffset":3468,"byteLength":3468},{"buffer":0,"byteOffset":6936,"byteLength":3072}],"accessors":[{"bufferView":0,"componentType":5126,"count":289,"type":"VEC3","min":[-64,0,-64],"max":[64,20,64]},{"bufferView":1,"componentType":5126,"count":289,"type":"VEC3"},{"bufferView":2,"componentType":5123,"count":1536,"type":"SCALAR"}]}
	padded = "${json}${Str.repeat(" ", (4 - json.count_utf8_bytes() % 4) % 4)}".to_utf8()
	List.join([le(1179937895), le(2), le(28 + padded.len() + bin.len()), le(padded.len()), le(1313821514), padded, le(bin.len()), le(5130562), bin])
}

crc = |bytes| {
	var $crc = 4294967295.U32
	for byte in bytes {
		$crc = $crc.bitwise_xor(byte.to_u32())
		for _ in range(8) {
			$crc = if $crc % 2 == 1 {
				($crc // 2).bitwise_xor(3988292384)
			} else {
				$crc // 2
			}
		}
	}
	$crc.bitwise_xor(4294967295).to_u64()
}

chunk = |name, bytes| {
	body = List.join([name.to_utf8(), bytes])
	List.join([be(bytes.len()), body, be(crc(body))])
}

png = |width, height_pixels, depth, kind, pixels| {
	stride = pixels.len() // height_pixels
	raw = range(height_pixels).join_map(|row| List.join([[0], pixels.sublist({ start: row.to_u64_wrap() * stride, len: stride })]))
	var $blocks = []
	for offset in range((raw.len() + 65534) // 65535).map(|i| i * 65535) {
		block = raw.sublist({ start: offset.to_u64_wrap(), len: 65535 })
		count = block.len()
		$blocks = $blocks.append(
			List.join([
				[
					if offset.to_u64_wrap() + count == raw.len() {
						1
					} else {
						0
					},
					(count % 256).to_u8_wrap(),
					(count // 256 % 256).to_u8_wrap(),
					((65535 - count) % 256).to_u8_wrap(),
					((65535 - count) // 256).to_u8_wrap(),
				],
				block,
			]),
		)
	}
	var $a = 1
	var $b = 0
	for byte in raw {
		$a = ($a + byte.to_u64()) % 65521
		$b = ($b + $a) % 65521
	}
	data = List.join([[120, 1], $blocks.join(), be($b * 65536 + $a)])
	List.join([[137, 80, 78, 71, 13, 10, 26, 10], chunk("IHDR", List.join([be(width), be(height_pixels), [depth, kind, 0, 0, 0]])), chunk("IDAT", data), chunk("IEND", [])])
}

range : U64 -> List(I64)
range = |count| List.repeat({}, count).map_with_index(|_, i| i.to_i64_wrap())

## Binary headers use the byte order required by GLB and PNG.
expect {
	le(0x12345678) == [0x78, 0x56, 0x34, 0x12]
}

## IEEE 754 encodes a negative ground coordinate exactly.
expect {
	float(-64.0) == [0, 0, 128, 194]
}

## PNG uses the standard CRC-32 check value.
expect {
	crc("123456789".to_utf8()) == 0xcbf43926
}

## Tree heights equal heightfield samples at grid intersections.
expect {
	height(0.0, 0.0) == sample(128, 128).to_f64() * 0.01
}

## The fixed random seed starts with the Park-Miller reference sequence.
expect {
	next(1) == 48271
}
