import assert from "node:assert/strict";
import { test } from "node:test";

import { contentTypeOf, isNewsDeskEmployee, myWorkflowLinks, stageLabelOf, withNewsDesk, workspaceHrefOf } from "./news-desk.ts";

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
  const info = new Map([["a", { headline: "Flood alert", contentType: "Poster", stageLabel: "Creative", workspaceHref: "/workflow/i1" }]]);
  const out = withNewsDesk([{ id: "a", title: "Poster" }, { id: "b", title: "Ordinary task" }], info);
  assert.equal(out[0].headline, "Flood alert");
  assert.equal(out[0].workspaceHref, "/workflow/i1");
  assert.deepEqual(out[1], { id: "b", title: "Ordinary task" });
});

test("news desk: a workflow stage opens its item's shared workspace; ordinary tasks do not", () => {
  assert.equal(workspaceHrefOf("i1", "WRITING"), "/workflow/i1");
  assert.equal(workspaceHrefOf("i1", "PUBLISHING"), "/workflow/i1");
  assert.equal(workspaceHrefOf(null, "WRITING"), null);
  assert.equal(workspaceHrefOf("p1", null), null, "a plain subtask keeps its task page");
});

test("my workflow: News Desk headline, row and Workspace open the same workflow workspace", () => {
  const stage = { id: "stage-1", parentId: "item-9", stageKind: "WRITING" };
  const desk = myWorkflowLinks(stage, true);
  assert.equal(desk.headline, "/workflow/item-9", "the item id, not the stage id");
  assert.equal(desk.row, "/workflow/item-9");
  assert.equal(desk.workspace, "/workflow/item-9");
  assert.equal(myWorkflowLinks({ ...stage, stageKind: "PUBLISHING" }, true).headline, "/workflow/item-9", "posting too");
});

test("my workflow: other departments keep their task-page title and plain row", () => {
  const other = myWorkflowLinks({ id: "stage-1", parentId: "item-9", stageKind: "CREATIVE" }, false);
  assert.equal(other.headline, "/tasks/stage-1");
  assert.equal(other.row, null);
  assert.equal(other.workspace, "/workflow/item-9", "the Workspace button is unchanged");
});
