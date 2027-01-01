@browser_smoke @discover_new_browser
Feature: New huddlz on an open Discover page
  Scenario: Someone far down the list can go and see what is new
    Given I am reading far down the list on Discover in a browser
    When someone publishes a huddl titled "Lantern walk"
    Then the offer to show it is in view and the page has not moved
    When I take up the offer with the keyboard
    Then the list with "Lantern walk" starts from the top, where the keyboard is too
