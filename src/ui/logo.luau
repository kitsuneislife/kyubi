--!strict
-- The logo: downloaded once from kyubi's repo, kept on disk, shown with getcustomasset. When the
-- executor lacks a function or the download fails, the name stays in text. Nothing waits for it.
export type Logo = { url: string, file: string }

local PNG = "\137PNG" -- how the file starts; an error page does not

return function(logo: Logo?, ready: (id: string) -> ())
	if not logo then
		return
	end
	task.spawn(function()
		local ok, id = pcall(function(): string?
			if not (getcustomasset and writefile and isfile) then
				return nil
			end
			if not isfile(logo.file) then
				local image = (game :: any):HttpGet(logo.url)
				if string.sub(image, 1, #PNG) ~= PNG then
					return nil
				end
				writefile(logo.file, image)
			end
			return getcustomasset(logo.file)
		end)
		if ok and id then
			ready(id)
		end
	end)
end
