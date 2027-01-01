@async @database @conn @push_notifications
Feature: Push notifications in the huddlz app
  As a member who uses the huddlz app
  I want my phone to tell me what my emails tell me
  So that I hear about my huddlz without opening my inbox

  Background:
    Given Maya is going to the huddl "Board Games"
    And Maya has notifications on in the app

  Scenario: A reminder reaches the phone and opens the huddl
    When the one-hour reminder for "Board Games" goes out
    Then Maya's phone shows "Starting soon: Board Games"
    And tapping it opens "Board Games"
    And Maya is also emailed "Starting soon: Board Games"

  Scenario: Turning one kind off on the phone leaves its email on
    Given Maya turns off "Reminder 1 hour before a huddl I'm going to" in the app
    When the one-hour reminder for "Board Games" goes out
    Then Maya's phone stays quiet
    And Maya is also emailed "Starting soon: Board Games"

  Scenario: Turning notifications off on the phone
    Given Maya turns notifications off in the app
    When the one-hour reminder for "Board Games" goes out
    Then Maya's phone stays quiet
    And Maya is also emailed "Starting soon: Board Games"

  Scenario: Essentials reach the phone without a switch
    When the organizer cancels "Board Games"
    Then Maya's phone shows "Cancelled: Board Games"
    And the app offers no switch for "A huddl I'm going to or waiting for was cancelled"

  Scenario: Someone else signs in on the same phone
    Given Theo signs in on Maya's phone and turns notifications on
    When the one-hour reminder for "Board Games" goes out
    Then the phone stays quiet

  Scenario: Changing a password signs the phone out of notifications
    Given Maya sets a new password on the website
    When the one-hour reminder for "Board Games" goes out
    Then Maya's phone stays quiet

  Scenario: The app is removed from the phone
    Given Maya has deleted the app
    When the 24-hour reminder for "Board Games" goes out
    And the one-hour reminder for "Board Games" goes out
    Then huddlz tried Maya's phone only once

  Scenario: What the app offers to begin with
    Then these are on in the app:
      | Reminder 1 hour before a huddl I'm going to |
      | Reminder 1 day before a huddl I'm going to  |
      | New huddl scheduled in a group I'm in       |
      | Someone RSVPd to a huddl I organize         |
    And these are off in the app:
      | Confirmation when I RSVP to a huddl                  |
      | Suggestion to join a group I've dropped in on        |
      | Reminder 1 week before a huddl I haven't RSVPd to    |
    And the app does not mention "Password changed"

  Scenario: A time added on the website reaches the phone and has its own switch there
    Given Maya chose to be reminded 5 hours before
    When "Board Games" is 5 hours away and its reminders go out
    Then Maya's phone shows "Today: Board Games"
    And the app has a switch for "Reminder 5 hours before a huddl I'm going to"

  Scenario: Choosing on the website to get one reminder by email only
    Given Maya turns off the phone "1 hour before" a huddl she's going to on the website
    When the one-hour reminder for "Board Games" goes out
    Then Maya's phone stays quiet
    And Maya is also emailed "Starting soon: Board Games"
