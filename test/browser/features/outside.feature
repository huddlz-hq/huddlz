@outside_browser
Feature: Outside without a model
  Scenario: A browser that can't draw the model lists the huddlz instead
    Given a public huddl titled "Morning Cowork" is coming up in St. Augustine
    And I have opened Outside in a browser
    When I open "Morning Cowork" from the list of huddlz outside
    Then I am on the page of "Morning Cowork"
