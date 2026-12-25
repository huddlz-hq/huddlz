import assert from "node:assert/strict"
import test from "node:test"

import {kindOf, subjectOf, suggestions} from "./kinds.mjs"

test("a huddl is acted out as what its title says it is", () => {
  assert.equal(kindOf("Salsa in the square"), "dance")
  assert.equal(kindOf("Board game night"), "games")
  assert.equal(kindOf("Riverside 5K + coffee"), "run")
  assert.equal(kindOf("Bring your dogs"), "dogs")
})

test("the title says more than the group's name", () => {
  assert.equal(kindOf("Potluck", "Cleveland Chess Club"), "food")
  assert.equal(kindOf("Tuesday night", "Cleveland Chess Club"), "games")
})

test("words that only look alike do not count", () => {
  assert.equal(kindOf("Artificial intelligence"), null)
  assert.equal(kindOf("Rundown of the budget"), null)
  assert.equal(kindOf(""), null)
})

test("the subject is the part of a title someone would search for", () => {
  assert.equal(subjectOf("Board game night", "games"), "board game")
  assert.equal(subjectOf("Yoga on the lawn", "yoga"), "yoga")
  assert.equal(subjectOf("Tuesday night", "games"), null)
  assert.equal(subjectOf("Say hello", "chat"), null)
})

test("suggestions come from huddlz that are on, one of each kind", () => {
  const real = suggestions([
    {title: "Yoga on the lawn", kind: "yoga"},
    {title: "Yoga at dawn", kind: "yoga"},
    {title: "Say hello", kind: "chat"},
    {title: "Salsa in the square", kind: "dance"},
  ]).filter(idea => idea.real)

  assert.deepEqual(
    real.map(idea => idea.word),
    ["yoga", "salsa"],
  )
})

test("a quiet place still gets ideas, marked as ideas", () => {
  const ideas = suggestions([{title: "Yoga on the lawn", kind: "yoga"}])
  const made = ideas.filter(idea => !idea.real)

  assert.ok(made.length >= 5)
  assert.ok(!made.some(idea => idea.kind === "yoga"))
})
