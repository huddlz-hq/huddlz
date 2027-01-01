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

  Scenario: A non-member hears nothing once a huddl becomes members-only
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Long Run" members-only
    And the owner renames "Long Run" to "Members Long Run"
    Then "maya730@example.com" is not told about any update to a huddl

  Scenario: A non-member hears nothing once the group becomes private
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Notification Access Runners" private
    And the owner renames "Long Run" to "Private Long Run"
    Then "maya730@example.com" is not told about any update to a huddl

  Scenario: Someone who loses their spot is told so, under the name they signed up for
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Long Run" members-only and renames it to "Surprise For Maya"
    Then "maya730@example.com" is told their spot at "Long Run" was released
    And "maya730@example.com" is not told about any update to a huddl

  Scenario: Someone who loses their spot with the whole group is not told the group's new name
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Notification Access Runners" private and renames it to "Runners Without Maya"
    Then "maya730@example.com" is told their spot at "Long Run" was released
    And nothing "maya730@example.com" is told mentions "Runners Without Maya"

  Scenario: Someone who loses their spot to an edit page left open is told the name they signed up for
    Given "owner730@example.com" drafted a huddl "Untitled Draft" in "Notification Access Runners"
    And the owner has the edit page for "Untitled Draft" open
    And the owner renames "Untitled Draft" to "Long Run"
    And the owner publishes "Long Run"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes the huddl members-only from the edit page they left open
    Then "maya730@example.com" is told their spot at "Long Run" was released

  Scenario: Losing a spot on one date of a series says which date
    Given a weekly series "Weekly Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to the next date of "Weekly Run"
    And "maya730@example.com" RSVPs to the second date of "Weekly Run"
    When the owner makes the second date of "Weekly Run" members-only
    Then "maya730@example.com" is told their spot on the second date of "Weekly Run" was released

  Scenario Outline: A former organizer is not told that a draft closed to them
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" drafted a huddl "Spring Plan" in "Notification Access Runners"
    And the owner removes "omar730@example.com" from "Notification Access Runners"
    And the owner renames "Spring Plan" to "Spring Relay Plan"
    When the owner makes "<closed>" <how>
    Then "omar730@example.com" is not told that any spot was released

    Examples:
      | closed                      | how          |
      | Spring Relay Plan           | members-only |
      | Notification Access Runners | private      |

  Scenario: Someone who already couldn't open the huddl is not told their spot was released
    Given a members-only huddl "Insider Run" exists in "Notification Access Runners"
    And "maya730@example.com" still holds a spot on "Insider Run"
    When the owner makes "Notification Access Runners" private
    Then "maya730@example.com" is not told that any spot was released

  Scenario: A member who keeps their spot is not told it was released
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" is a member of "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Long Run" members-only
    Then "maya730@example.com" is not told that any spot was released

  Scenario: A member is told about an update to a members-only huddl
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" is a member of "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner makes "Long Run" members-only
    And the owner renames "Long Run" to "Members Long Run"
    Then "maya730@example.com" is told that "Members Long Run" was updated

  Scenario: A former organizer is not told about a draft edited after they lost the role
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" drafted a huddl "Spring Plan" in "Notification Access Runners"
    And the owner makes "omar730@example.com" a member again in "Notification Access Runners"
    When the owner renames "Spring Plan" to "Spring Relay Plan"
    Then "omar730@example.com" is not told about any update to a huddl

  Scenario: A former organizer is not told about a whole-series edit to drafts they scheduled
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" drafted a weekly series "Spring Plan" in "Notification Access Runners"
    And the owner makes "omar730@example.com" a member again in "Notification Access Runners"
    When the owner renames the whole "Spring Plan" series to "Spring Relay Plan"
    Then "omar730@example.com" is not told about any update to a huddl

  Scenario: An organizer is told about an edit to a draft they hold a spot on
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" drafted a huddl "Spring Plan" in "Notification Access Runners"
    When the owner renames "Spring Plan" to "Spring Relay Plan"
    Then "omar730@example.com" is told that "Spring Relay Plan" was updated

  Scenario: A former member is not told about a huddl they still hold a spot on
    Given an upcoming huddl "Insider Run" exists in "Notification Access Insiders"
    And "maya730@example.com" is a member of "Notification Access Insiders"
    And "maya730@example.com" RSVPs to "Insider Run"
    And the owner removes "maya730@example.com" from "Notification Access Insiders"
    And "maya730@example.com" still holds a spot on "Insider Run"
    When the owner renames "Insider Run" to "Insider Night Run"
    Then "maya730@example.com" is not told about any update to a huddl

  Scenario: A queued update is not emailed to someone who loses access while it waits
    Given an upcoming huddl "Insider Run" exists in "Notification Access Insiders"
    And "maya730@example.com" is a member of "Notification Access Insiders"
    And "maya730@example.com" RSVPs to "Insider Run"
    When the owner renames "Insider Run" to "Insider Night Run"
    And the owner removes "maya730@example.com" from "Notification Access Insiders"
    Then "maya730@example.com" is not emailed about any update to a huddl

  Scenario: A non-member who lost access is not told about a whole-series edit
    Given a weekly series "Weekly Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to the next date of "Weekly Run"
    When the owner makes "Notification Access Runners" private
    And the owner renames the whole "Weekly Run" series to "Private Weekly Run"
    Then "maya730@example.com" is not told about any update to a huddl

  Scenario: A cancelled date does not bring someone who lost access back into a whole-series edit
    Given a weekly series "Weekly Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to the second date of "Weekly Run"
    And the owner makes the second date of "Weekly Run" members-only
    And the owner cancels the second date of "Weekly Run"
    When the owner renames the whole "Weekly Run" series to "Weekly Long Run"
    Then "maya730@example.com" is not told about any update to a huddl

  Scenario: A member is told about a whole-series edit
    Given a weekly series "Weekly Run" exists in "Notification Access Runners"
    And "maya730@example.com" is a member of "Notification Access Runners"
    And "maya730@example.com" RSVPs to the next date of "Weekly Run"
    When the owner renames the whole "Weekly Run" series to "Weekly Long Run"
    Then "maya730@example.com" is told that the "Weekly Long Run" series was updated

  Scenario: Someone who lost access is not told when the huddl is cancelled
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    And the owner makes "Long Run" members-only
    When the owner cancels "Long Run" because "The trail is flooded"
    Then "maya730@example.com" is not told about any cancelled huddl

  Scenario: A queued cancellation is still emailed once the group has become private
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner cancels "Long Run" because "The trail is flooded"
    And the owner makes "Notification Access Runners" private
    Then "maya730@example.com" is told that "Long Run" was cancelled because "The trail is flooded"

  Scenario: A non-member with a spot on a public huddl is told when it is cancelled
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    When the owner cancels "Long Run" because "The trail is flooded"
    Then "maya730@example.com" is told that "Long Run" was cancelled because "The trail is flooded"

  Scenario: A member with a spot on a members-only huddl is told when it is cancelled
    Given an upcoming huddl "Insider Run" exists in "Notification Access Insiders"
    And "maya730@example.com" is a member of "Notification Access Insiders"
    And "maya730@example.com" RSVPs to "Insider Run"
    When the owner cancels "Insider Run" because "The trail is flooded"
    Then "maya730@example.com" is told that "Insider Run" was cancelled because "The trail is flooded"

  Scenario: A reminder does not reach someone who can no longer see the huddl
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    And the owner makes "Long Run" members-only
    When "Long Run" is a day away and reminders go out
    Then "maya730@example.com" gets no reminder about any huddl

  Scenario: A huddl a drop-in can no longer open does not use up their one suggestion to join
    Given an upcoming huddl "Long Run" exists in "Notification Access Runners"
    And an upcoming huddl "Track Night" exists in "Notification Access Runners"
    And "maya730@example.com" RSVPs to "Long Run"
    And "maya730@example.com" RSVPs to "Track Night"
    And the owner makes "Long Run" members-only
    When "Long Run" ended a day ago and suggestions to join go out
    Then "maya730@example.com" receives no email about joining "Notification Access Runners"
    When "Track Night" ended a day ago and suggestions to join go out
    Then "maya730@example.com" receives an email suggesting they join "Notification Access Runners"
    And it says they RSVPd to "Track Night"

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

  Scenario: A failed series generation is reported to the organizer who scheduled it
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" scheduled a weekly series "Weekly Run" in "Notification Access Runners" whose dates cannot be generated
    When the last attempt to generate the dates of "Weekly Run" fails
    Then "omar730@example.com" is told that the dates of "Weekly Run" need attention
    And "owner730@example.com" is not told that any huddl's dates need attention

  Scenario: A failed series generation is reported to the owner once its creator no longer organizes the group
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" scheduled a weekly series "Weekly Run" in "Notification Access Runners" whose dates cannot be generated
    And the owner makes "omar730@example.com" a member again in "Notification Access Runners"
    When the last attempt to generate the dates of "Weekly Run" fails
    Then "owner730@example.com" is told that the dates of "Weekly Run" need attention
    And "omar730@example.com" is not told that any huddl's dates need attention

  Scenario: A failed series generation is reported to the owner once its creator has left the group
    Given "omar730@example.com" is an organizer of "Notification Access Runners"
    And "omar730@example.com" scheduled a weekly series "Weekly Run" in "Notification Access Runners" whose dates cannot be generated
    And the owner removes "omar730@example.com" from "Notification Access Runners"
    When the last attempt to generate the dates of "Weekly Run" fails
    Then "owner730@example.com" is told that the dates of "Weekly Run" need attention
    And "omar730@example.com" is not told that any huddl's dates need attention
