@async @database @conn @huddl_reminders
Feature: Reminders for the people who are going
  As a person with a spot at a huddl
  I want one reminder that says when it really starts
  So that I can trust it, and nobody without a spot is told they are going

  Background:
    Given the following users exist:
      | email                      | display_name |
      | maya+reminders@example.com | Maya Chen    |
      | june+reminders@example.com | June Park    |
      | theo+reminders@example.com | Theo Ellis   |
    And a public group "Reminder Board Gamers" exists with owner "maya+reminders@example.com"
    And an upcoming huddl "Board Games" exists in "Reminder Board Gamers"
    And "Board Games" has room for 2 people
    And "theo+reminders@example.com" RSVPs to "Board Games"

  Scenario: Someone on the waitlist is not reminded
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When "Board Games" is a day away and reminders go out
    And "Board Games" is an hour away and reminders go out
    Then "june+reminders@example.com" gets no reminder about any huddl
    And "theo+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: A reminder already on its way stops when its person is back on the waitlist
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When "Board Games" is an hour away and reminders go out
    And "theo+reminders@example.com" gives up their spot on "Board Games"
    And "theo+reminders@example.com" is on the waitlist for "Board Games"
    Then "theo+reminders@example.com" is emailed no reminders

  Scenario: Someone who got a spot from the waitlist is reminded
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    And "maya+reminders@example.com" gives up their spot on "Board Games"
    When "Board Games" is an hour away and reminders go out
    Then "june+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: A huddl scheduled at the last minute sends one reminder
    When "Board Games" starts in 40 minutes and every due reminder goes out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |

  Scenario: A huddl scheduled 90 minutes ahead is reminded about once, in its last hour
    When "Board Games" starts in 90 minutes and every due reminder goes out
    Then "theo+reminders@example.com" is emailed no reminders
    When "Board Games" starts in 55 minutes and every due reminder goes out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |

  Scenario: A reminder for a huddl later the same day says today
    When "Board Games" starts later today and every due reminder goes out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Today: Board Games |

  Scenario: Someone on the waitlist hears about a new time without a calendar entry
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When the owner moves "Board Games" an hour later
    Then "june+reminders@example.com" is told "Board Games" was updated, without a calendar entry
    And "theo+reminders@example.com" is told "Board Games" was updated, with a calendar entry
