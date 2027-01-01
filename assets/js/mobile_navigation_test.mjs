import assert from "node:assert/strict"
import test from "node:test"

import {MobileNavigation} from "./mobile_navigation.mjs"

class FakeClassList {
  constructor() {
    this.values = new Set()
  }

  add(value) {
    this.values.add(value)
  }

  remove(value) {
    this.values.delete(value)
  }

  contains(value) {
    return this.values.has(value)
  }
}

class FakeElement {
  constructor(documentRef) {
    this.document = documentRef
    this.attributes = new Map()
    this.classList = new FakeClassList()
    this.dataset = {}
    this.focusable = []
    this.closestMatches = new Set()
    this.isConnected = true
  }

  setAttribute(name, value) {
    this.attributes.set(name, value)
  }

  removeAttribute(name) {
    this.attributes.delete(name)
  }

  hasAttribute(name) {
    return this.attributes.has(name)
  }

  getAttribute(name) {
    return this.attributes.get(name) ?? null
  }

  focus() {
    this.document.activeElement = this
  }

  contains(element) {
    return element === this || this.focusable.includes(element)
  }

  querySelectorAll() {
    return this.focusable
  }

  getClientRects() {
    return [{}]
  }

  closest(selector) {
    return this.closestMatches.has(selector) ? this : null
  }
}

class FakeEventTarget {
  constructor() {
    this.listeners = new Map()
  }

  addEventListener(name, handler) {
    this.listeners.set(name, handler)
  }

  removeEventListener(name) {
    this.listeners.delete(name)
  }
}

function setup({mobile = true} = {}) {
  const documentRef = new FakeEventTarget()
  documentRef.body = new FakeElement(documentRef)
  documentRef.activeElement = null

  const trigger = new FakeElement(documentRef)
  const drawer = new FakeElement(documentRef)
  const scrim = new FakeElement(documentRef)
  const background = new FakeElement(documentRef)
  const closeButton = new FakeElement(documentRef)
  const brandLink = new FakeElement(documentRef)
  const firstLink = new FakeElement(documentRef)
  const lastLink = new FakeElement(documentRef)
  drawer.focusable = [brandLink, closeButton, firstLink, lastLink]

  trigger.closestMatches.add("[data-mobile-nav-trigger]")
  scrim.closestMatches.add("[data-mobile-nav-scrim]")
  closeButton.closestMatches.add("[data-mobile-nav-close]")
  firstLink.closestMatches.add("#mobile-navigation-drawer a[href]")

  const elements = new Map([
    ["[data-mobile-nav-trigger]", trigger],
    ["#mobile-navigation-drawer", drawer],
    ["[data-mobile-nav-scrim]", scrim],
    ["[data-mobile-nav-background]", background],
    ["[data-mobile-nav-close]", closeButton]
  ])
  documentRef.querySelector = selector => elements.get(selector)
  documentRef.querySelectorAll = selector => [elements.get(selector)].flat().filter(Boolean)

  const mediaQuery = new FakeEventTarget()
  mediaQuery.matches = mobile
  const windowRef = new FakeEventTarget()
  windowRef.matchMedia = () => mediaQuery

  const navigation = new MobileNavigation(documentRef, windowRef)
  assert.equal(navigation.mount(), true)

  return {
    navigation,
    documentRef,
    windowRef,
    elements,
    mediaQuery,
    trigger,
    drawer,
    scrim,
    background,
    closeButton,
    brandLink,
    firstLink,
    lastLink
  }
}

function keyEvent(key, {shiftKey = false} = {}) {
  return {
    key,
    shiftKey,
    defaultPrevented: false,
    preventDefault() {
      this.defaultPrevented = true
    }
  }
}

test("opens with focus in the drawer and makes the background inert", () => {
  const {navigation, documentRef, trigger, drawer, background, closeButton} = setup()

  assert.equal(drawer.hasAttribute("inert"), true)
  navigation.open()

  assert.equal(drawer.dataset.mobileNavState, "open")
  assert.equal(drawer.hasAttribute("inert"), false)
  assert.equal(background.hasAttribute("inert"), true)
  assert.equal(trigger.attributes.get("aria-expanded"), "true")
  assert.equal(documentRef.activeElement, closeButton)
})

test("Escape closes the drawer and restores focus to the hamburger", () => {
  const {navigation, documentRef, trigger, drawer, background} = setup()
  navigation.open()
  const event = keyEvent("Escape")

  navigation.handleKeydown(event)

  assert.equal(event.defaultPrevented, true)
  assert.equal(drawer.dataset.mobileNavState, "closed")
  assert.equal(background.hasAttribute("inert"), false)
  assert.equal(trigger.attributes.get("aria-expanded"), "false")
  assert.equal(documentRef.activeElement, trigger)
})

test("closing goes back to the trigger that opened the drawer", () => {
  const {navigation, documentRef, elements, trigger} = setup()
  const second = new FakeElement(documentRef)
  second.closestMatches.add("[data-mobile-nav-trigger]")
  elements.set("[data-mobile-nav-trigger]", [trigger, second])
  navigation.resolveElements()

  navigation.handleClick({target: second})
  assert.equal(trigger.attributes.get("aria-expanded"), "true")
  assert.equal(second.attributes.get("aria-expanded"), "true")

  navigation.handleKeydown(keyEvent("Escape"))
  assert.equal(second.attributes.get("aria-expanded"), "false")
  assert.equal(documentRef.activeElement, second)
})

test("Tab and Shift+Tab wrap within the drawer", () => {
  const {navigation, documentRef, brandLink, lastLink} = setup()
  navigation.open()

  documentRef.activeElement = lastLink
  const tab = keyEvent("Tab")
  navigation.handleKeydown(tab)
  assert.equal(tab.defaultPrevented, true)
  assert.equal(documentRef.activeElement, brandLink)

  documentRef.activeElement = brandLink
  const shiftTab = keyEvent("Tab", {shiftKey: true})
  navigation.handleKeydown(shiftTab)
  assert.equal(shiftTab.defaultPrevented, true)
  assert.equal(documentRef.activeElement, lastLink)
})

test("the trigger, close control, and backdrop all update drawer state", () => {
  const {navigation, documentRef, trigger, scrim, closeButton} = setup()

  navigation.handleClick({target: trigger})
  assert.equal(navigation.opened, true)
  assert.equal(documentRef.activeElement, closeButton)

  navigation.handleClick({target: closeButton})
  assert.equal(navigation.opened, false)
  assert.equal(documentRef.activeElement, trigger)

  navigation.handleClick({target: trigger})
  navigation.handleClick({target: scrim})
  assert.equal(navigation.opened, false)
  assert.equal(documentRef.activeElement, trigger)
})

test("following a drawer link closes without stealing navigation focus", () => {
  const {navigation, documentRef, firstLink, closeButton} = setup()
  navigation.open()
  firstLink.focus()

  navigation.handleClick({target: firstLink})

  assert.equal(navigation.opened, false)
  assert.equal(documentRef.activeElement, firstLink)
  assert.notEqual(documentRef.activeElement, closeButton)
})

test("switching to desktop removes drawer and background restrictions", () => {
  const {navigation, mediaQuery, drawer, background, trigger} = setup()
  navigation.open()

  mediaQuery.matches = false
  navigation.handleBreakpointChange()

  assert.equal(drawer.dataset.mobileNavState, "desktop")
  assert.equal(drawer.hasAttribute("inert"), false)
  assert.equal(background.hasAttribute("inert"), false)
  assert.equal(trigger.attributes.get("aria-expanded"), "false")
})

test("live navigation swaps in the freshly rendered drawer and closes it", () => {
  const {navigation, documentRef, windowRef, elements, drawer, trigger, firstLink} = setup()
  navigation.open()
  navigation.handleClick({target: firstLink})

  for (const element of elements.values()) element.isConnected = false
  const previousDrawer = elements.get("#mobile-navigation-drawer")
  elements.set("#mobile-navigation-drawer", undefined)
  windowRef.listeners.get("phx:page-loading-stop")()
  assert.equal(navigation.drawer, previousDrawer, "keeps the old nodes until the new chrome exists")

  const nextDrawer = new FakeElement(documentRef)
  const nextTrigger = new FakeElement(documentRef)
  const nextBackground = new FakeElement(documentRef)
  elements.set("#mobile-navigation-drawer", nextDrawer)
  elements.set("[data-mobile-nav-trigger]", nextTrigger)
  elements.set("[data-mobile-nav-background]", nextBackground)

  windowRef.listeners.get("phx:page-loading-stop")()

  assert.equal(navigation.drawer, nextDrawer)
  assert.equal(nextDrawer.dataset.mobileNavState, "closed")
  assert.equal(nextDrawer.hasAttribute("inert"), true)
  assert.equal(nextBackground.hasAttribute("inert"), false)
  assert.equal(nextTrigger.attributes.get("aria-expanded"), "false")

  navigation.open()
  assert.equal(nextDrawer.dataset.mobileNavState, "open")
  assert.equal(drawer.dataset.mobileNavState, "closed")
  assert.equal(trigger.attributes.get("aria-expanded"), "false")
})
