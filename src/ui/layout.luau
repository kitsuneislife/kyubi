--!strict
-- Sizes and positions. Pure arithmetic in pixels.
local Layout = {}

-- userPercent is the Menu size setting (80 to 130).
function Layout.scale(viewWidth: number, viewHeight: number, touch: boolean, userPercent: number): number
	local fit = math.min(viewWidth / 1000, viewHeight / 620)
	return math.clamp(fit, if touch then 0.9 else 0.8, 1.25) * userPercent / 100
end

-- Window size before scaling. It never exceeds the safe area.
function Layout.window(viewWidth: number, viewHeight: number, touch: boolean, scale: number): (number, number)
	local margin = if touch then 8 else 16
	local width = (viewWidth - margin * 2) / scale
	local height = (viewHeight - margin * 2) / scale
	return math.floor(math.min(width, if touch then 860 else 748)), math.floor(math.min(height, 500))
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
