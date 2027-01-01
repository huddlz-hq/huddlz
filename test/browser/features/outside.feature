@outside_browser
Feature: Outside without a model
  Scenario: A browser that can't draw the model lists the huddlz instead
    Given a public huddl titled "Morning Cowork" is coming up in St. Augustine
    And I have opened Outside in a browser
    When I open "Morning Cowork" from the list of huddlz outside
    Then I am on the page of "Morning Cowork"

  Scenario: What people do after Outside is counted for it, and not for Discover
    Given a public huddl titled "Morning Cowork" is coming up in St. Augustine
    And I have opened Outside in a browser as someone signed in
    When I open "Morning Cowork" from the list of huddlz outside
    And my connection drops and comes back on the page of "Morning Cowork"
    And I RSVP on the page of "Morning Cowork"
    And I go on to Discover
    Then Outside has 1 visit, 1 huddl opened and 1 RSVP
    And Discover has 1 visit, 0 huddlz opened and 0 RSVPs

  Scenario: The list stays after someone says what they think
    Given a public huddl titled "Morning Cowork" is coming up in St. Augustine
    And I have opened Outside in a browser as someone signed in
    When I say I like Outside in a browser
    And I open "Morning Cowork" from the list of huddlz outside
    Then I am on the page of "Morning Cowork"
