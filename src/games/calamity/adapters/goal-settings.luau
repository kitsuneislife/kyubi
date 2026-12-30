-- How the goals read settings.
return function(ctx)
	function ctx.setting(id) return ctx.store:get(id) end
end
