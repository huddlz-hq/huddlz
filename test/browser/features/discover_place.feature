@browser_smoke @mobile @discover_place_browser
Feature: Choosing a place in Discover on a phone
  On a narrow screen the filters share one row that slides sideways. The
  places matching what is typed open over the results, within reach.

  Scenario: A matching place can be tapped
    Given I have opened Discover in a narrow browser
    When I type "saint" as the place to look near
    And I tap the matching place "Saint Augustine"
    Then Discover looks near "Saint Augustine, FL, USA"
