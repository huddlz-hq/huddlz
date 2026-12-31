@async @database @conn
Feature: Hearing about new huddlz in a group
  As a member of a group
  I want one message when huddlz are added, however many dates there are
  So that I hear about them without being flooded

  Background:
    Given "Board Gamers" has a member, and an organizer besides its owner

  Scenario: A new series is announced once and says that it repeats
    When the owner schedules a weekly series
    Then the member gets one email, about a new huddl that repeats every week
    And the member's notifications say once that the new huddl repeats every week

  Scenario: Adding dates to a series sends one message
    Given the owner scheduled a weekly series
    When the owner extends the series by 3 weeks
    Then the member gets one email, about 3 more dates
    And that email opens the first of the new dates

  Scenario: The person who made a huddl isn't told about it when someone else publishes it
    Given the organizer drafted a huddl
    When the owner publishes the draft
    Then the member gets one email, about the new huddl
    And the organizer gets no email
