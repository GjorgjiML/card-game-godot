"""Decode an .aseprite file into PNGs without needing the Aseprite CLI.

Implements just enough of the Aseprite file format
(https://github.com/aseprite/aseprite/blob/main/docs/ase-file-specs.md)
to flatten visible layers into one PNG per frame and to crop any user-defined
slices into their own PNGs.
"""

from __future__ import annotations

import io
import json
import os
import struct
import sys
import zlib
from dataclasses import dataclass, field

from PIL import Image


# ---------- low-level readers ----------------------------------------------


class Reader:
	def __init__(self, data: bytes) -> None:
		self.buf = io.BytesIO(data)

	def tell(self) -> int:
		return self.buf.tell()

	def seek(self, pos: int) -> None:
		self.buf.seek(pos)

	def read(self, n: int) -> bytes:
		return self.buf.read(n)

	def u8(self) -> int:
		return self.read(1)[0]

	def u16(self) -> int:
		return struct.unpack("<H", self.read(2))[0]

	def s16(self) -> int:
		return struct.unpack("<h", self.read(2))[0]

	def u32(self) -> int:
		return struct.unpack("<I", self.read(4))[0]

	def s32(self) -> int:
		return struct.unpack("<i", self.read(4))[0]

	def string(self) -> str:
		length = self.u16()
		return self.read(length).decode("utf-8", errors="replace")


# ---------- data classes ----------------------------------------------------


@dataclass
class Layer:
	flags: int
	kind: int  # 0 normal, 1 group, 2 tilemap
	child_level: int
	blend_mode: int
	opacity: int
	name: str

	@property
	def visible(self) -> bool:
		return bool(self.flags & 1)


@dataclass
class Cel:
	layer_index: int
	x: int
	y: int
	opacity: int
	width: int
	height: int
	pixels: bytes  # RGBA8


@dataclass
class SliceKey:
	frame: int
	x: int
	y: int
	w: int
	h: int


@dataclass
class Slice:
	name: str
	keys: list[SliceKey] = field(default_factory=list)


@dataclass
class AseFile:
	width: int
	height: int
	color_depth: int
	frame_count: int
	layers: list[Layer] = field(default_factory=list)
	cels_per_frame: list[list[Cel]] = field(default_factory=list)
	slices: list[Slice] = field(default_factory=list)


# ---------- parser ----------------------------------------------------------


def parse_aseprite(path: str) -> AseFile:
	with open(path, "rb") as fp:
		data = fp.read()

	r = Reader(data)
	# header
	_file_size = r.u32()
	magic = r.u16()
	if magic != 0xA5E0:
		raise ValueError(f"not an aseprite file (magic=0x{magic:04X})")
	frame_count = r.u16()
	width = r.u16()
	height = r.u16()
	color_depth = r.u16()
	if color_depth != 32:
		raise NotImplementedError(
			f"only 32-bit RGBA aseprite files are supported (got {color_depth}bpp)"
		)
	r.u32()  # flags
	r.u16()  # deprecated speed
	r.u32()  # 0
	r.u32()  # 0
	r.u8()  # transparent palette index
	r.read(3)  # reserved
	r.u16()  # number of colors
	r.u8()  # pixel width
	r.u8()  # pixel height
	r.s16()  # grid x
	r.s16()  # grid y
	r.u16()  # grid width
	r.u16()  # grid height
	r.read(84)  # reserved

	ase = AseFile(width=width, height=height, color_depth=color_depth, frame_count=frame_count)

	for _ in range(frame_count):
		frame_start = r.tell()
		frame_size = r.u32()
		fmagic = r.u16()
		if fmagic != 0xF1FA:
			raise ValueError(f"bad frame magic 0x{fmagic:04X}")
		old_chunks = r.u16()
		r.u16()  # frame duration
		r.read(2)  # reserved
		new_chunks = r.u32()
		chunk_count = new_chunks if new_chunks != 0 else old_chunks

		cels: list[Cel] = []
		for _c in range(chunk_count):
			chunk_start = r.tell()
			chunk_size = r.u32()
			chunk_type = r.u16()
			payload_end = chunk_start + chunk_size

			if chunk_type == 0x2004:  # layer
				flags = r.u16()
				kind = r.u16()
				child = r.u16()
				r.u16()  # default w
				r.u16()  # default h
				blend = r.u16()
				opacity = r.u8()
				r.read(3)  # reserved
				name = r.string()
				ase.layers.append(
					Layer(
						flags=flags,
						kind=kind,
						child_level=child,
						blend_mode=blend,
						opacity=opacity,
						name=name,
					)
				)
			elif chunk_type == 0x2005:  # cel
				layer_index = r.u16()
				cx = r.s16()
				cy = r.s16()
				opacity = r.u8()
				cel_type = r.u16()
				r.s16()  # z-index
				r.read(5)  # reserved
				if cel_type in (0, 2):
					cw = r.u16()
					ch = r.u16()
					raw_size = payload_end - r.tell()
					raw = r.read(raw_size)
					if cel_type == 2:
						pixels = zlib.decompress(raw)
					else:
						pixels = raw
					cels.append(
						Cel(
							layer_index=layer_index,
							x=cx,
							y=cy,
							opacity=opacity,
							width=cw,
							height=ch,
							pixels=pixels,
						)
					)
				elif cel_type == 1:
					# linked cel - copy from referenced frame, not used for single-frame files
					linked_frame = r.u16()
					src = ase.cels_per_frame[linked_frame]
					for c in src:
						if c.layer_index == layer_index:
							cels.append(c)
							break
				# tilemap cel (3) intentionally skipped
			elif chunk_type == 0x2022:  # slice
				num_keys = r.u32()
				flags = r.u32()
				r.u32()  # reserved
				name = r.string()
				slc = Slice(name=name)
				for _k in range(num_keys):
					frame_no = r.u32()
					sx = r.s32()
					sy = r.s32()
					sw = r.u32()
					sh = r.u32()
					if flags & 1:  # 9-patches
						r.s32(); r.s32(); r.u32(); r.u32()
					if flags & 2:  # pivot
						r.s32(); r.s32()
					slc.keys.append(SliceKey(frame=frame_no, x=sx, y=sy, w=sw, h=sh))
				ase.slices.append(slc)

			r.seek(payload_end)

		ase.cels_per_frame.append(cels)
		r.seek(frame_start + frame_size)

	return ase


# ---------- compositing -----------------------------------------------------


def _bgra_to_rgba_image(width: int, height: int, pixels: bytes) -> Image.Image:
	# Aseprite stores 32bpp as R,G,B,A bytes - already PIL's "RGBA" order.
	return Image.frombytes("RGBA", (width, height), pixels)


def flatten_frame(ase: AseFile, frame_index: int) -> Image.Image:
	canvas = Image.new("RGBA", (ase.width, ase.height), (0, 0, 0, 0))
	for cel in ase.cels_per_frame[frame_index]:
		layer = ase.layers[cel.layer_index]
		if not layer.visible or layer.kind == 1:
			continue
		if cel.width == 0 or cel.height == 0:
			continue
		cel_img = _bgra_to_rgba_image(cel.width, cel.height, cel.pixels)
		# combined opacity = layer.opacity * cel.opacity / 255
		combined = (layer.opacity * cel.opacity) // 255
		if combined < 255:
			alpha = cel_img.split()[3].point(lambda v, m=combined: v * m // 255)
			cel_img.putalpha(alpha)
		canvas.alpha_composite(cel_img, dest=(cel.x, cel.y))
	return canvas


# ---------- main ------------------------------------------------------------


def _slug(name: str) -> str:
	out = []
	for ch in name.strip():
		if ch.isalnum():
			out.append(ch.lower())
		elif ch in (" ", "-", "_", "/"):
			out.append("_")
	slug = "".join(out).strip("_") or "slice"
	return slug


def main(argv: list[str]) -> int:
	if len(argv) < 3:
		print("usage: extract_aseprite.py <input.aseprite> <out_dir>")
		return 2
	src, out_dir = argv[1], argv[2]
	os.makedirs(out_dir, exist_ok=True)

	ase = parse_aseprite(src)
	print(
		f"loaded {os.path.basename(src)}: "
		f"{ase.width}x{ase.height}, {ase.frame_count} frame(s), "
		f"{len(ase.layers)} layer(s), {len(ase.slices)} slice(s)"
	)

	base_name = os.path.splitext(os.path.basename(src))[0]
	base_slug = _slug(base_name)

	frames: list[Image.Image] = []
	for i in range(ase.frame_count):
		img = flatten_frame(ase, i)
		frames.append(img)
		fname = f"{base_slug}.png" if ase.frame_count == 1 else f"{base_slug}_frame{i:02d}.png"
		out_path = os.path.join(out_dir, fname)
		img.save(out_path)
		print(f"  wrote {out_path} ({img.width}x{img.height})")

	# Slices: crop from frame 0 by default (single-frame file in our case).
	for slc in ase.slices:
		if not slc.keys:
			continue
		key = slc.keys[0]
		frame = frames[min(key.frame, len(frames) - 1)]
		box = (key.x, key.y, key.x + key.w, key.y + key.h)
		piece = frame.crop(box)
		fname = f"{_slug(slc.name)}.png"
		out_path = os.path.join(out_dir, fname)
		piece.save(out_path)
		print(f"  slice '{slc.name}' -> {out_path} ({piece.width}x{piece.height})")

	# If no slices were authored, fall back to detecting connected components
	# in the frame's alpha channel and exporting each island as its own PNG.
	if not ase.slices and frames:
		# Optional sidecar: <input>.names.json maps {"part01": "card_holder", ...}
		names_path = os.path.splitext(src)[0] + ".names.json"
		name_map: dict[str, str] = {}
		if os.path.exists(names_path):
			try:
				with open(names_path, "r", encoding="utf-8") as fp:
					name_map = json.load(fp)
				print(f"  using names from {names_path}")
			except (OSError, json.JSONDecodeError) as e:
				print(f"  warning: could not read {names_path}: {e}")

		islands = _detect_islands(frames[0])
		for idx, (box, area) in enumerate(islands):
			piece = frames[0].crop(box)
			default_key = f"part{idx + 1:02d}"
			pretty = name_map.get(default_key)
			fname = (
				f"{_slug(pretty)}.png" if pretty else f"{base_slug}_{default_key}.png"
			)
			out_path = os.path.join(out_dir, fname)
			piece.save(out_path)
			print(
				f"  island #{idx + 1} -> {out_path} "
				f"({piece.width}x{piece.height}, {area} px)"
			)

	return 0


# ---------- island detection (alpha-based flood fill) -----------------------


def _detect_islands(
	img: Image.Image,
	alpha_threshold: int = 8,
	min_area: int = 256,
	close_gap: int = 6,
) -> list[tuple[tuple[int, int, int, int], int]]:
	"""Return bounding boxes of connected non-transparent regions, sorted by area desc.

	`close_gap` dilates the alpha mask before flood fill so islands separated by
	thin gaps (a few px of transparency) are still treated as one component.
	"""
	w, h = img.size
	src_alpha = img.split()[3].tobytes()
	if close_gap > 0:
		alpha = _dilate_mask(src_alpha, w, h, alpha_threshold, close_gap)
	else:
		alpha = src_alpha
	visited = bytearray(w * h)
	results: list[tuple[tuple[int, int, int, int], int]] = []

	for start_y in range(h):
		row_off = start_y * w
		for start_x in range(w):
			i = row_off + start_x
			if visited[i] or alpha[i] < alpha_threshold:
				continue
			# iterative flood fill (4-connected)
			min_x = max_x = start_x
			min_y = max_y = start_y
			area = 0
			stack = [(start_x, start_y)]
			while stack:
				x, y = stack.pop()
				j = y * w + x
				if visited[j] or alpha[j] < alpha_threshold:
					continue
				visited[j] = 1
				area += 1
				if x < min_x: min_x = x
				if x > max_x: max_x = x
				if y < min_y: min_y = y
				if y > max_y: max_y = y
				if x > 0: stack.append((x - 1, y))
				if x + 1 < w: stack.append((x + 1, y))
				if y > 0: stack.append((x, y - 1))
				if y + 1 < h: stack.append((x, y + 1))
			if area >= min_area:
				results.append(((min_x, min_y, max_x + 1, max_y + 1), area))

	# Tighten each box back to the *original* alpha so dilated halo doesn't
	# inflate the saved crops; recompute area from the original mask too.
	tight: list[tuple[tuple[int, int, int, int], int]] = []
	for (x0, y0, x1, y1), _area in results:
		nx0, ny0, nx1, ny1 = x1, y1, x0, y0
		real_area = 0
		for y in range(y0, y1):
			row_off = y * w
			for x in range(x0, x1):
				if src_alpha[row_off + x] >= alpha_threshold:
					real_area += 1
					if x < nx0: nx0 = x
					if y < ny0: ny0 = y
					if x + 1 > nx1: nx1 = x + 1
					if y + 1 > ny1: ny1 = y + 1
		if real_area >= min_area:
			tight.append(((nx0, ny0, nx1, ny1), real_area))

	# Merge boxes that obviously belong together: same vertical column with a
	# small gap (e.g. a card-holder rim sitting just above its body).
	tight = _merge_stacked_boxes(tight, max_gap=24, min_x_overlap=0.7)

	tight.sort(key=lambda it: it[1], reverse=True)
	return tight


def _merge_stacked_boxes(
	items: list[tuple[tuple[int, int, int, int], int]],
	max_gap: int,
	min_x_overlap: float,
) -> list[tuple[tuple[int, int, int, int], int]]:
	boxes = [list(b) for b, _ in items]
	areas = [a for _, a in items]
	changed = True
	while changed:
		changed = False
		for i in range(len(boxes)):
			for j in range(i + 1, len(boxes)):
				a = boxes[i]
				b = boxes[j]
				ox = max(0, min(a[2], b[2]) - max(a[0], b[0]))
				min_w = min(a[2] - a[0], b[2] - b[0])
				if min_w <= 0 or ox / min_w < min_x_overlap:
					continue
				gap = max(a[1], b[1]) - min(a[3], b[3])
				if gap > max_gap:
					continue
				boxes[i] = [
					min(a[0], b[0]),
					min(a[1], b[1]),
					max(a[2], b[2]),
					max(a[3], b[3]),
				]
				areas[i] = areas[i] + areas[j]
				del boxes[j]
				del areas[j]
				changed = True
				break
			if changed:
				break
	return [((b[0], b[1], b[2], b[3]), areas[k]) for k, b in enumerate(boxes)]


def _dilate_mask(alpha: bytes, w: int, h: int, threshold: int, radius: int) -> bytes:
	"""Box-dilate the binary alpha mask by `radius` pixels using two 1D passes."""
	binary = bytearray(w * h)
	for i, v in enumerate(alpha):
		if v >= threshold:
			binary[i] = 1

	# horizontal pass
	tmp = bytearray(w * h)
	for y in range(h):
		row_off = y * w
		# rolling sum of `binary` over a (2*radius+1) window
		count = 0
		for x in range(-radius, w + radius):
			add = x + radius
			rem = x - radius - 1
			if 0 <= add < w:
				count += binary[row_off + add]
			if 0 <= rem < w:
				count -= binary[row_off + rem]
			if 0 <= x < w:
				tmp[row_off + x] = 1 if count > 0 else 0

	# vertical pass
	out = bytearray(w * h)
	for x in range(w):
		count = 0
		for y in range(-radius, h + radius):
			add = y + radius
			rem = y - radius - 1
			if 0 <= add < h:
				count += tmp[add * w + x]
			if 0 <= rem < h:
				count -= tmp[rem * w + x]
			if 0 <= y < h:
				out[y * w + x] = 255 if count > 0 else 0

	return bytes(out)


if __name__ == "__main__":
	raise SystemExit(main(sys.argv))
