@async @database @conn @notification_access
Feature: News about a huddl reaches only the people who can open it
  As an organizer
  I want notifications about a huddl to follow who can see it now
  So that someone who lost access is not told what it has become

  Background:
    Given the following users exist:
      | email                | display_name   |
      | owner730@example.com | Owner Olive    |
      | omar730@example.com  | Omar Organizer |
      | maya730@example.com  | Maya Chen      |
    And a public group "Notification Access Runners" exists with owner "owner730@example.com"
    And a private group "Notification Access Insiders" exists with owner "owner730@example.com"

  Scenario: A member's RSVP to a members-only huddl is confirmed by email
    Given an upcoming huddl "Insider Run" exists in "Notification Access Insiders"
    And "maya730@example.com" is a member of "Notification Access Insiders"
    When "maya730@example.com" RSVPs to "Insider Run"
    Then "maya730@example.com" is emailed a confirmation of their RSVP to "Insider Run"

  Scenario: A member is reminded by email about a members-only huddl
    Given an upcoming huddl "Insider Run" exists in "Notification Access Insiders"
    And "maya730@example.com" is a member of "Notification Access Insiders"
    And "maya730@example.com" RSVPs to "Insider Run"
    When "Insider Run" is a day away and reminders go out
    Then "maya730@example.com" is emailed a reminder that "Insider Run" is tomorrow
    When "Insider Run" is an hour away and reminders go out
    Then "maya730@example.com" is emailed a reminder that "Insider Run" is starting soon

  Scenario: A member is emailed when a spot opens on a members-only huddl
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "Long Run" has room for 1 people
    And "maya730@example.com" is a member of "Notification Access Runners"
    And the owner makes "Long Run" members-only
    And "maya730@example.com" is on the waitlist for "Long Run"
    When "owner730@example.com" gives up their spot on "Long Run"
    Then "maya730@example.com" is emailed that they got a spot at "Long Run"
