package main

import "core:encoding/json"
import "core:testing"

// Guards against fmt placeholders like "{...}" leaking into the JSON-LD.
@(test)
json_ld_is_valid_json :: proc(t: ^testing.T) {
	// The generator never frees (see main.odin), so let the test runner skip leak reports.
	context.allocator = context.temp_allocator
	defer free_all(context.temp_allocator)

	r := parse_recipe(`# Test "Bread"
Servings: 1 loaf
Prep: 15 minutes
Cook: 1 hour
Image: images/test.jpg
Author: Jane Doe
Published: 2026-12-21
Category: Bread
Cuisine: American
Keywords: a, b
A {braced} description.

## Ingredients
- 1 cup flour

## Steps
1. Bake.
2. Cool.
`)
	out := recipe_json_ld(r)
	v, err := json.parse_string(out)
	testing.expectf(t, err == nil, "invalid JSON (%v):\n%s", err, out)
	obj := v.(json.Object)
	testing.expect_value(t, obj["image"].(json.Array)[0].(json.String), SITE_URL + "images/test.jpg")
	testing.expect_value(t, obj["author"].(json.Object)["name"].(json.String), "Jane Doe")
	testing.expect_value(t, obj["datePublished"].(json.String), "2026-12-21")
	testing.expect_value(t, obj["recipeCategory"].(json.String), "Bread")
	testing.expect_value(t, obj["recipeCuisine"].(json.String), "American")
	testing.expect_value(t, obj["keywords"].(json.String), "a, b")
	testing.expect_value(t, len(obj["recipeInstructions"].(json.Array)), 2)
}
