@async @database @conn @huddl_reminders
Feature: Reminders for the people who are going
  As a person with a spot at a huddl
  I want reminders at the times that suit me
  So that I don't forget, and nobody without a spot is told they are going

  Background:
    Given the following users exist:
      | email                      | display_name |
      | maya+reminders@example.com | Maya Chen    |
      | june+reminders@example.com | June Park    |
      | theo+reminders@example.com | Theo Ellis   |
    And a public group "Reminder Board Gamers" exists with owner "maya+reminders@example.com"
    And an upcoming huddl "Board Games" exists in "Reminder Board Gamers"
    And "Board Games" is 5 weeks away
    And "Board Games" has room for 2 people
    And "theo+reminders@example.com" RSVPs to "Board Games"

  Scenario: Someone on the waitlist is not reminded
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When "Board Games" is 1 day away and reminders go out
    And "Board Games" is 1 hour away and reminders go out
    Then "june+reminders@example.com" gets no reminder about any huddl
    And "theo+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: A reminder already on its way stops when its person is back on the waitlist
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When "Board Games" is 1 hour away and reminders go out
    And "theo+reminders@example.com" gives up their spot on "Board Games"
    And "theo+reminders@example.com" is on the waitlist for "Board Games"
    Then "theo+reminders@example.com" is emailed no reminders

  Scenario: Someone who got a spot from the waitlist is reminded
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    And "maya+reminders@example.com" gives up their spot on "Board Games"
    When "Board Games" is 1 hour away and reminders go out
    Then "june+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: People who haven't chosen are reminded a day and an hour before
    When "Board Games" is 1 week away and reminders go out
    And "Board Games" is 1 day away and reminders go out
    And "Board Games" is 5 hours away and reminders go out
    And "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Tomorrow: Board Games      |
      | Starting soon: Board Games |

  Scenario: People who chose their own times are reminded at those
    Given "theo+reminders@example.com" chose to be reminded 1 week, 5 hours and 1 hour before
    When "Board Games" is 1 week away and reminders go out
    And "Board Games" is 1 day away and reminders go out
    And "Board Games" is 5 hours away and reminders go out
    And "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | (its date): Board Games    |
      | Today: Board Games         |
      | Starting soon: Board Games |

  Scenario: Each reminder goes out once
    When "Board Games" is 1 day away and reminders go out
    And reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Tomorrow: Board Games |

  Scenario: Two reminders that come due together are sent as one
    Given "theo+reminders@example.com" chose to be reminded 90 minutes and 1 hour before
    When "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |
    When "theo+reminders@example.com" follows the link in that reminder to stop getting it
    Then they are told they won't get "Reminder 1 hour before a huddl I'm going to"

  Scenario: A time that had passed before someone RSVPd is skipped
    Given "june+reminders@example.com" chose to be reminded 1 day and 1 hour before
    And "maya+reminders@example.com" gives up their spot on "Board Games"
    When "Board Games" is 1 day away
    And "june+reminders@example.com" RSVPs to "Board Games"
    And reminders go out
    Then "june+reminders@example.com" gets no reminder about any huddl
    And "theo+reminders@example.com" is emailed a reminder that "Board Games" is tomorrow
    When "Board Games" is 1 hour away and reminders go out
    Then "june+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: A huddl that moves reminds people again before its new time
    When "Board Games" is 1 hour away and reminders go out
    And the owner moves "Board Games" an hour later
    And reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |
    When "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |
      | Starting soon: Board Games |

  Scenario: A huddl moved from a page opened before its reminder went out reminds people again
    Given the owner opens "Board Games" to edit it
    When "Board Games" is 1 hour away and reminders go out
    And the owner moves it an hour later from the page they have open
    And "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed these reminders:
      | Starting soon: Board Games |
      | Starting soon: Board Games |

  Scenario: However many reminders go out, the bell counts a huddl once
    When "Board Games" is 1 day away and reminders go out
    And "Board Games" is 1 hour away and reminders go out
    Then the bell shows "theo+reminders@example.com" one unread notification, "Reminder: Board Games (1 hour before)"

  Scenario: A reminder's link stops that one and leaves the others
    When "Board Games" is 1 day away and reminders go out
    And "theo+reminders@example.com" follows the link in that reminder to stop getting it
    Then they are told they won't get "Reminder 1 day before a huddl I'm going to"
    When "Board Games" is 1 hour away and reminders go out
    Then "theo+reminders@example.com" is emailed a reminder that "Board Games" is starting soon

  Scenario: Someone on the waitlist hears about a new time without a calendar entry
    Given "june+reminders@example.com" is on the waitlist for "Board Games"
    When the owner moves "Board Games" an hour later
    Then "june+reminders@example.com" is told "Board Games" was updated, without a calendar entry
    And "theo+reminders@example.com" is told "Board Games" was updated, with a calendar entry
