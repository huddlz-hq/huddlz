@browser_smoke @live_motion_browser
Feature: Motion on an open page
  Scenario: Huddlz come and go on an open group page with a little motion
    Given I have a group's page open in a browser
    When someone publishes a huddl titled "Lantern walk"
    Then "Lantern walk" moves into the list
    When "Lantern walk" is cancelled
    Then "Lantern walk" fades away and leaves nothing behind
