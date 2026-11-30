<*
 File › Import .glb and files dropped onto the window: a level opens behind the scene,
 a cutscene file is refused, anything else is a character.
*>
module crig;

import std::io::path;

<*
 Bring in the .glb at `path` as what `glb_kind` says it is.
 A file whose JSON does not read goes the character's way, whose load says what is wrong with it.

 @param path : "Path to the .glb or .gltf file"

 @return "False, with a notice, when it is refused"
*>
fn bool AppState.import_glb(&self, String path)
{
	GlbKind? kind = glb_kind(path);
	if (catch kind)
	{
		self.request_add_character(path);
		return true;
	}
	switch (kind)
	{
		case CUTSCENE:
			self.@notice("%s is a cutscene file: Rigsmith writes these and doesn't open them", base_name(path));
			return false;
		case LEVEL:
			bool again = self.has_level() && self.level_path == path;
			String old = self.has_level() && !again ? base_name(self.level_path).copy(mem) : "";
			defer if (old.len > 0) old.free(mem);
			if (!self.open_level(path, frame: !self.has_mesh())) return false;
			if (again)
			{
				self.@notice("the level %s is open already", base_name(path));
			}
			else if (old.len > 0)
			{
				self.@notice("Opening the level %s… · replaces %s", base_name(path), old);
			}
			else
			{
				self.@notice("Opening the level %s…", base_name(path));
			}
			return true;
		case CHARACTER:
			self.request_add_character(path);
			return true;
	}
}

<*
 Import files dropped onto the window, one local path per line as `c3w::Window.take_drops` returns.
 Every `.glb` or `.gltf` goes through `import_glb` and is serviced at once so a multi-file drop
 brings them all in; non-glTF neighbours are skipped when a glTF came with them, and a drop with
 none says so in a notice.

 @param paths : "Newline-separated local file paths"

 @return "Whether any dropped path was acted on"
*>
fn bool AppState.drop_files(&self, String paths)
{
	bool any_gltf = false;
	String rejected = "";
	usz at = 0;
	while (at < paths.len)
	{
		usz end = at;
		while (end < paths.len && paths[end] != '\n') end++;
		String line = paths[at:end - at];
		at = end + 1;
		while (line.len > 0 && line[^1] == '\r') line = line[:line.len - 1];
		while (line.len > 1 && line[^1] == '/') line = line[:line.len - 1];
		if (line.len == 0) continue;

		if (!is_gltf_name(line) || path::is_dir((Path)line))
		{
			if (rejected.len == 0) rejected = line;
			continue;
		}

		any_gltf = true;
		(void)self.import_glb(line);
		if (self.pending_add.len > 0) self.service_pending_add();
	}

	if (!any_gltf)
	{
		if (rejected.len == 0) return false;
		self.@notice("%s is not a .glb or .gltf file", base_name(rejected));
	}
	self.refresh_ui();
	return true;
}
