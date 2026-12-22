// Recipe site generator.
//
// Turns Markdown recipes into static HTML pages. Each page carries a
// schema.org/Recipe block (JSON-LD) that Apple's "Start Cooking" reads.
//
// Usage:
//     odin run src -- site recipes/*.md
//
//     first argument   the folder to write the site into
//     the rest         recipe Markdown files (see recipes/banana-bread.md)
//
// Memory: this is a short-lived program, so everything is allocated with
// context.allocator and never freed. The OS takes it back on exit.
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

Recipe :: struct {
	slug:        string, // file name without ".md"; the page is <slug>.html
	name:        string,
	description: string,
	servings:    string,
	prep_min:    int,
	cook_min:    int,
	ingredients: [dynamic]string,
	steps:       [dynamic]string,
}

main :: proc() {
	if len(os.args) < 3 {
		fmt.eprintln("usage: recipe-gen <output-folder> <recipe.md>...")
		os.exit(1)
	}

	out_dir := os.args[1]
	if !os.exists(out_dir) {
		if err := os.make_directory(out_dir); err != nil {
			fmt.eprintln("could not create", out_dir, "-", os.error_string(err))
			os.exit(1)
		}
	}

	recipes: [dynamic]Recipe
	for path in os.args[2:] {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil {
			fmt.eprintln("could not read", path, "-", os.error_string(err))
			os.exit(1)
		}
		r := parse_recipe(string(data))
		r.slug = file_stem(path)
		write_file(out_dir, fmt.aprintf("%s.html", r.slug), render_recipe(r))
		append(&recipes, r)
	}
	write_file(out_dir, "index.html", render_index(recipes[:]))
}

write_file :: proc(dir, name, text: string) {
	path := fmt.aprintf("%s/%s", dir, name)
	if err := os.write_entire_file(path, transmute([]u8)text); err != nil {
		fmt.eprintln("could not write", path, "-", os.error_string(err))
		os.exit(1)
	}
	fmt.println("wrote", path)
}

// "recipes/banana-bread.md" -> "banana-bread"
file_stem :: proc(path: string) -> string {
	name := path
	if slash := strings.last_index_byte(name, '/'); slash >= 0 {
		name = name[slash + 1:]
	}
	if dot := strings.last_index_byte(name, '.'); dot > 0 {
		name = name[:dot]
	}
	return name
}


// ---------------------------------------------------------------------------
// Parsing
//
// The Markdown shape we accept:
//
//     # Title
//     Servings: 1 loaf
//     Prep: 15 minutes
//     Cook: 1 hour
//     Any other line up here becomes the description.
//
//     ## Ingredients
//     - one ingredient per bullet
//
//     ## Steps
//     1. one step per numbered line
// ---------------------------------------------------------------------------

Section :: enum {
	Header,
	Ingredients,
	Steps,
	Other,
}

parse_recipe :: proc(text: string) -> (r: Recipe) {
	section := Section.Header
	rest := text
	for raw in strings.split_lines_iterator(&rest) {
		line := strings.trim_space(raw)
		if line == "" {
			continue
		}

		switch {
		case strings.has_prefix(line, "## "):
			heading := strings.trim_space(line[3:])
			if strings.equal_fold(heading, "ingredients") {
				section = .Ingredients
			} else if strings.equal_fold(heading, "steps") {
				section = .Steps
			} else {
				section = .Other
			}
		case strings.has_prefix(line, "# "):
			r.name = strings.trim_space(line[2:])
		case section == .Header:
			parse_header_line(&r, line)
		case section == .Ingredients:
			if item, ok := list_item(line); ok {
				append(&r.ingredients, item)
			}
		case section == .Steps:
			if item, ok := list_item(line); ok {
				append(&r.steps, item)
			}
		}
	}
	return
}

// "Servings: 1 loaf", "Prep: 15 minutes", "Cook: 1 hour".
// Anything else under the title is added to the description.
parse_header_line :: proc(r: ^Recipe, line: string) {
	if colon := strings.index_byte(line, ':'); colon > 0 {
		key := strings.trim_space(line[:colon])
		value := strings.trim_space(line[colon + 1:])
		if strings.equal_fold(key, "servings") {
			r.servings = value
			return
		}
		if strings.equal_fold(key, "prep") {
			r.prep_min = parse_minutes(value)
			return
		}
		if strings.equal_fold(key, "cook") {
			r.cook_min = parse_minutes(value)
			return
		}
	}
	if r.description == "" {
		r.description = line
	} else {
		r.description = fmt.aprintf("%s %s", r.description, line)
	}
}

// "- 2 cups flour" or "3. Bake 25 minutes" -> the text after the marker.
list_item :: proc(line: string) -> (text: string, ok: bool) {
	if strings.has_prefix(line, "- ") || strings.has_prefix(line, "* ") {
		return strings.trim_space(line[2:]), true
	}
	digits := 0
	for digits < len(line) && line[digits] >= '0' && line[digits] <= '9' {
		digits += 1
	}
	if digits > 0 && strings.has_prefix(line[digits:], ". ") {
		return strings.trim_space(line[digits + 2:]), true
	}
	return "", false
}

// "15 minutes", "1 hour", "1 hr 10 min" -> total minutes.
// A number with no unit after it counts as minutes.
parse_minutes :: proc(text: string) -> int {
	total, number := 0, 0
	rest := text
	for word in strings.fields_iterator(&rest) {
		if n, ok := strconv.parse_int(word); ok {
			number = n
		} else if word[0] == 'h' || word[0] == 'H' {
			total += number * 60
			number = 0
		} else if word[0] == 'm' || word[0] == 'M' {
			total += number
			number = 0
		}
	}
	return total + number
}


// ---------------------------------------------------------------------------
// Rendering
// ---------------------------------------------------------------------------

STYLE :: `body { font-family: -apple-system, system-ui, sans-serif; font-size: 1.25rem; line-height: 1.5; max-width: 40rem; margin: 2rem auto; padding: 0 1rem; color: #222; }
h1 { line-height: 1.2; }
li { margin-bottom: 0.5rem; }
.meta { color: #555; }
a { color: #a0461e; }`

render_recipe :: proc(r: Recipe) -> string {
	b := strings.builder_make()

	fmt.sbprintf(&b, `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>%s</title>
<style>
%s
</style>
<script type="application/ld+json">
%s
</script>
</head>
<body>
<p><a href="index.html">All recipes</a></p>
<h1>%s</h1>
`, html(r.name), STYLE, recipe_json_ld(r), html(r.name))

	if r.description != "" {
		fmt.sbprintf(&b, "<p>%s</p>\n", html(r.description))
	}

	// "Serves 1 loaf · Prep 15 min · Cook 1 hr · Total 1 hr 15 min"
	meta: [dynamic]string
	if r.servings != "" do append(&meta, fmt.aprintf("Serves %s", r.servings))
	if r.prep_min > 0 do append(&meta, fmt.aprintf("Prep %s", human_duration(r.prep_min)))
	if r.cook_min > 0 do append(&meta, fmt.aprintf("Cook %s", human_duration(r.cook_min)))
	if r.prep_min > 0 && r.cook_min > 0 {
		append(&meta, fmt.aprintf("Total %s", human_duration(r.prep_min + r.cook_min)))
	}
	if len(meta) > 0 {
		joined := strings.join(meta[:], " · ")
		fmt.sbprintf(&b, "<p class=\"meta\">%s</p>\n", html(joined))
	}

	strings.write_string(&b, "<h2>Ingredients</h2>\n<ul>\n")
	for item in r.ingredients {
		fmt.sbprintf(&b, "<li>%s</li>\n", html(item))
	}
	strings.write_string(&b, "</ul>\n<h2>Steps</h2>\n<ol>\n")
	for step in r.steps {
		fmt.sbprintf(&b, "<li>%s</li>\n", html(step))
	}
	strings.write_string(&b, "</ol>\n</body>\n</html>\n")

	return strings.to_string(b)
}

// The schema.org/Recipe data, written straight into the page so it's
// there without any JavaScript running.
recipe_json_ld :: proc(r: Recipe) -> string {
	b := strings.builder_make()

	fmt.sbprintf(&b, `{
  "@context": "https://schema.org",
  "@type": "Recipe",
  "name": %s`, json(r.name))

	if r.description != "" do fmt.sbprintf(&b, ",\n  \"description\": %s", json(r.description))
	if r.servings != "" do fmt.sbprintf(&b, ",\n  \"recipeYield\": %s", json(r.servings))
	if r.prep_min > 0 do fmt.sbprintf(&b, ",\n  \"prepTime\": %s", json(iso_duration(r.prep_min)))
	if r.cook_min > 0 do fmt.sbprintf(&b, ",\n  \"cookTime\": %s", json(iso_duration(r.cook_min)))
	if r.prep_min > 0 || r.cook_min > 0 {
		fmt.sbprintf(&b, ",\n  \"totalTime\": %s", json(iso_duration(r.prep_min + r.cook_min)))
	}

	strings.write_string(&b, ",\n  \"recipeIngredient\": [")
	for item, i in r.ingredients {
		fmt.sbprintf(&b, "%s\n    %s", i > 0 ? "," : "", json(item))
	}
	strings.write_string(&b, "\n  ],\n  \"recipeInstructions\": [")
	for step, i in r.steps {
		fmt.sbprintf(&b, "%s\n    { \"@type\": \"HowToStep\", \"text\": %s }", i > 0 ? "," : "", json(step))
	}
	strings.write_string(&b, "\n  ]\n}")

	return strings.to_string(b)
}

render_index :: proc(recipes: []Recipe) -> string {
	b := strings.builder_make()
	fmt.sbprintf(&b, `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Recipes</title>
<style>
%s
</style>
</head>
<body>
<h1>Recipes</h1>
<ul>
`, STYLE)
	for r in recipes {
		fmt.sbprintf(&b, "<li><a href=\"%s.html\">%s</a></li>\n", html(r.slug), html(r.name))
	}
	strings.write_string(&b, "</ul>\n</body>\n</html>\n")
	return strings.to_string(b)
}


// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

// 75 -> "PT1H15M", the ISO 8601 duration format schema.org expects.
iso_duration :: proc(minutes: int) -> string {
	h, m := minutes / 60, minutes % 60
	if h > 0 && m > 0 do return fmt.aprintf("PT%dH%dM", h, m)
	if h > 0 do return fmt.aprintf("PT%dH", h)
	return fmt.aprintf("PT%dM", m)
}

// 75 -> "1 hr 15 min", for people.
human_duration :: proc(minutes: int) -> string {
	h, m := minutes / 60, minutes % 60
	if h > 0 && m > 0 do return fmt.aprintf("%d hr %d min", h, m)
	if h > 0 do return fmt.aprintf("%d hr", h)
	return fmt.aprintf("%d min", m)
}

// Escapes text for HTML.
html :: proc(s: string) -> string {
	b := strings.builder_make()
	for c in s {
		switch c {
		case '&': strings.write_string(&b, "&amp;")
		case '<': strings.write_string(&b, "&lt;")
		case '>': strings.write_string(&b, "&gt;")
		case '"': strings.write_string(&b, "&quot;")
		case:     strings.write_rune(&b, c)
		}
	}
	return strings.to_string(b)
}

// Quotes and escapes text as a JSON string.
json :: proc(s: string) -> string {
	b := strings.builder_make()
	strings.write_byte(&b, '"')
	for c in s {
		switch c {
		case '"':  strings.write_string(&b, `\"`)
		case '\\': strings.write_string(&b, `\\`)
		case '\n': strings.write_string(&b, `\n`)
		case '\t': strings.write_string(&b, `\t`)
		case '<':  strings.write_string(&b, `\u003c`) // so "</script>" can't end the block early
		case:
			if c < 0x20 {
				fmt.sbprintf(&b, `\u%04x`, int(c))
			} else {
				strings.write_rune(&b, c)
			}
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}
