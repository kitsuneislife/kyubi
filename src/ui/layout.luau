--!strict
-- Sizes and positions. Pure arithmetic in pixels.
local Layout = {}

-- userPercent is the Menu size setting (80 to 130). Screens taller than 1080 get a larger menu.
function Layout.scale(viewHeight: number, touch: boolean, userPercent: number): number
	return (if touch then 1 else math.clamp(viewHeight / 1080, 1, 1.5)) * userPercent / 100
end

-- Window size before scaling: 880 x 600, or what fits.
function Layout.window(viewWidth: number, viewHeight: number, touch: boolean, scale: number): (number, number)
	local side, top = if touch then 8 else 16, if touch then 6 else 16
	local width = (viewWidth - side * 2) / scale
	local height = (viewHeight - top * 2) / scale
	return math.floor(math.min(width, 880)), math.floor(math.min(height, 600))
end

-- Keeps a box of the given on-screen size inside the view.
function Layout.clamp(x: number, y: number, width: number, height: number, viewWidth: number, viewHeight: number): (number, number)
	return math.clamp(x, 0, math.max(0, viewWidth - width)), math.clamp(y, 0, math.max(0, viewHeight - height))
end

function Layout.ratio(value: number, min: number, max: number): number
	return math.clamp((value - min) / (max - min), 0, 1)
end

-- Unsnapped value for a pointer at x on a track.
function Layout.valueAt(x: number, left: number, width: number, min: number, max: number): number
	if width <= 0 then
		return min
	end
	return min + math.clamp((x - left) / width, 0, 1) * (max - min)
end

return Layout
