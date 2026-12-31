@async @database @conn
Feature: Changing how many people can come
  As someone going to a huddl
  I want to hear only about changes to my plans
  So that a different limit doesn't look like news for me

  Background:
    Given someone is going to a full huddl and someone else is on its waitlist

  Scenario: Raising the limit only tells the person who gets a spot
    When the organizer raises the limit
    Then the person who was waiting gets one email, saying they're in
    And the person who was going gets no email

  Scenario: A new time still reaches everyone, whatever happens to the limit
    When the organizer raises the limit and changes the start time
    Then the person who was going gets one email, saying the start time and the limit changed
