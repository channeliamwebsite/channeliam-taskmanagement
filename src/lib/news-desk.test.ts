import assert from "node:assert/strict";
import { test } from "node:test";

import { contentTypeOf, isNewsDeskEmployee, stageLabelOf, withNewsDesk } from "./news-desk.ts";

test("news desk: content type from the item's stage titles", () => {
  assert.equal(contentTypeOf([{ stageKind: "WRITING", title: "Content writing" }, { stageKind: "CREATIVE", title: "Poster" }]), "Poster + Article");
  assert.equal(contentTypeOf([{ stageKind: "CREATIVE", title: "Instagram reel" }]), "Reel");
  assert.equal(contentTypeOf([{ stageKind: "CREATIVE", title: "Explainer video" }, { stageKind: "PUBLISHING", title: "Publish (Video): x" }]), "Video");
  assert.equal(contentTypeOf([{ stageKind: "WRITING", title: "Caption" }]), "Article", "unrecognised writing counts as an article");
  assert.equal(contentTypeOf([{ stageKind: "CREATIVE", title: "Design" }]), null, "unrecognised creative adds nothing");
  assert.equal(contentTypeOf([]), null);
  assert.equal(contentTypeOf([{ stageKind: "CREATIVE", title: "Poster" }, { stageKind: "CREATIVE", title: "poster v2" }]), "Poster", "no duplicates");
});

test("news desk: stage labels", () => {
  assert.equal(stageLabelOf("WRITING"), "Writing");
  assert.equal(stageLabelOf("CREATIVE"), "Creative");
  assert.equal(stageLabelOf("PUBLISHING"), "Posting");
  assert.equal(stageLabelOf(null), null);
});

test("news desk: only employees whose department code is NEWS", () => {
  assert.ok(isNewsDeskEmployee("INDIVIDUAL", "NEWS"));
  assert.ok(!isNewsDeskEmployee("INDIVIDUAL", "CREATIVE"));
  assert.ok(!isNewsDeskEmployee("INDIVIDUAL", null));
  assert.ok(!isNewsDeskEmployee("ADMIN", "NEWS"), "managers keep the full layout");
});

test("news desk: rows without workflow info are unchanged", () => {
  const info = new Map([["a", { headline: "Flood alert", contentType: "Poster", stageLabel: "Creative" }]]);
  const out = withNewsDesk([{ id: "a", title: "Poster" }, { id: "b", title: "Ordinary task" }], info);
  assert.equal(out[0].headline, "Flood alert");
  assert.deepEqual(out[1], { id: "b", title: "Ordinary task" });
});
