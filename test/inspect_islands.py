from PIL import Image

im = Image.open("assets/hatc_assets.png")
w, h = im.size
a = im.split()[3].load()


def x_range_segments(x0: int, x1: int) -> None:
	on = False
	start = 0
	for y in range(h):
		has = any(a[x, y] > 8 for x in range(x0, x1))
		if has and not on:
			start = y
			on = True
		if not has and on:
			print(f"  segment y={start}..{y - 1} (h={y - start})")
			on = False
	if on:
		print(f"  segment y={start}..{h - 1} (h={h - start})")


def y_range_segments(y0: int, y1: int) -> None:
	on = False
	start = 0
	for x in range(w):
		has = any(a[x, y] > 8 for y in range(y0, y1))
		if has and not on:
			start = x
			on = True
		if not has and on:
			print(f"  segment x={start}..{x - 1} (w={x - start})")
			on = False
	if on:
		print(f"  segment x={start}..{w - 1} (w={w - start})")


print("Vertical segments in x=620..1000 (brown holder area):")
x_range_segments(620, 1000)
print()
print("Horizontal segments at y=200..400 (card backs row):")
y_range_segments(200, 400)
