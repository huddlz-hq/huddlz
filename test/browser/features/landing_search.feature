@landing_browser
Feature: From the landing page to the results
  Scenario: A search from the landing page ends on the results
    Given a public huddl titled "Riverside Sketch Walk" is upcoming
    And I have opened the landing page in a browser
    When I search the landing page for "sketch"
    Then "Riverside Sketch Walk" is there to open

  Scenario: Going back from the results asks the question again
    Given a public huddl titled "Riverside Sketch Walk" is upcoming
    And I have opened the landing page in a browser
    When I search the landing page for "sketch"
    And "Riverside Sketch Walk" is there to open
    And I go back
    Then I can search the landing page for "falconry"
    And nobody has started "falconry"
