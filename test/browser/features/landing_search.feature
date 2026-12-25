@landing_browser
Feature: From the landing page to the results
  Background:
    Given a public huddl titled "Riverside Sketch Walk" is upcoming
    And I have opened the landing page in a browser

  Scenario: A search from the landing page leads to a huddl
    When I search the landing page for "sketch"
    And I open "Riverside Sketch Walk" from the results
    Then I am on the page of "Riverside Sketch Walk"

  Scenario: Browsing everything from the landing page leads to a huddl
    When I browse everything from the landing page
    And I open "Riverside Sketch Walk" from the results
    Then I am on the page of "Riverside Sketch Walk"

  Scenario: Going back from the results asks the question again
    When I search the landing page for "sketch"
    And "Riverside Sketch Walk" is in the results
    And I go back
    Then I can search the landing page for "falconry"
    And nobody has started "falconry"

  Scenario: Going forward again returns to the results
    When I search the landing page for "sketch"
    And "Riverside Sketch Walk" is in the results
    And I go back
    And I am asked what I am into
    And I go forward
    And I open "Riverside Sketch Walk" from the results
    Then I am on the page of "Riverside Sketch Walk"
