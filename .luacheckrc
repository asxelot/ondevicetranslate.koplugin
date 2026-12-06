-- Same rules as KOReader's own .luacheckrc.
std = "luajit"
unused_args = false
self = false
globals = { "G_reader_settings", "G_defaults", "table.pack", "table.unpack" }
read_globals = { "_ENV" }

files["spec/**/*.lua"].std = "+busted"
ignore = {
    "631", -- line is too long (KOReader doesn't enforce a width either)
}
