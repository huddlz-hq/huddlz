@browser_smoke @mobile @admin_overview_browser
Feature: The admin overview on a phone
  Scenario: What I opened stays open when I look at another period
    Given I have the admin overview open on a phone
    And the chart of people who joined is out of the way
    When I ask to see it over time and open "Neighborhood watch"
    And I switch to "12 months"
    Then the chart of people who joined covers the last 12 months
    And I can read how the "Neighborhood watch" is counted

  Scenario: Letting go of a day leaves the keyboard with the list
    Given I have the admin overview open on a phone
    When I pick the day with "Night walk" on it and let go of it again
    Then the keyboard is at "Up next"
