@async @database @conn @former_member_spots
Feature: Spots are released when a membership ends
  As an organizer of members-only huddlz
  I want a person's spots released when they stop being a member
  So that seats, who's going and huddl notices stay with people who can open the huddl

  Background:
    Given the following users exist:
      | email                    | display_name |
      | owner-spots@example.com  | Owner Olive  |
      | fran-spots@example.com   | Former Fran  |
      | wren-spots@example.com   | Waiting Wren |
    And a private group "Quiet Readers" exists with owner "owner-spots@example.com"
    And "fran-spots@example.com" is a member of "Quiet Readers"
    And "wren-spots@example.com" is a member of "Quiet Readers"
    And the huddl "Chapter Night" exists in group "Quiet Readers" hosted by "owner-spots@example.com"

  Scenario: Removing a member releases their spot to the next person waiting
    Given "Chapter Night" has room for 2 people
    And "fran-spots@example.com" has RSVPed to "Chapter Night"
    And "wren-spots@example.com" is on the waitlist for "Chapter Night"
    And I am signed in as "owner-spots@example.com"
    When I open the organizer roster for "Quiet Readers"
    And I choose "Remove from group" from the menu for "Former Fran"
    And I confirm with "Remove from group"
    Then "fran-spots@example.com" is no longer attending "Chapter Night"
    And "wren-spots@example.com" is confirmed for "Chapter Night"
    And "wren-spots@example.com" has one notification about getting a spot at "Chapter Night"
    And "fran-spots@example.com" is told they were removed from "Quiet Readers" and lost their RSVPs

  Scenario: Leaving a group releases a place on the waitlist
    Given "Chapter Night" has room for 1 people
    And "fran-spots@example.com" is on the waitlist for "Chapter Night"
    And I am signed in as "fran-spots@example.com"
    When I visit the group page for "Quiet Readers"
    And I click "Leave group"
    And I click "Yes, leave group"
    Then "fran-spots@example.com" is no longer attending "Chapter Night"

  Scenario: A huddl page left open shows the seat changing hands
    Given "Chapter Night" has room for 2 people
    And "fran-spots@example.com" has RSVPed to "Chapter Night"
    And "wren-spots@example.com" is on the waitlist for "Chapter Night"
    And I am signed in as "wren-spots@example.com"
    And I have the page for "Chapter Night" open
    When the owner removes "fran-spots@example.com" from "Quiet Readers"
    Then the page I left open shows that I am going
    And the page I left open does not name "Former Fran" among the people going

  Scenario: A former member sees the unavailable page for a private huddl they had open
    Given "fran-spots@example.com" has RSVPed to "Chapter Night"
    And I am signed in as "fran-spots@example.com"
    And I have the page for "Chapter Night" open
    When "fran-spots@example.com" leaves "Quiet Readers"
    Then the page I left open shows the same unavailable page as a fresh visit

  Scenario: A spot on a huddl that is open to everyone stays
    Given a public group "Open Readers" exists with owner "owner-spots@example.com"
    And "fran-spots@example.com" is a member of "Open Readers"
    And the huddl "Open Mic" exists in group "Open Readers" hosted by "owner-spots@example.com"
    And a members-only huddl "Inner Circle" exists in "Open Readers"
    And "fran-spots@example.com" has RSVPed to "Open Mic"
    And "fran-spots@example.com" has RSVPed to "Inner Circle"
    When "fran-spots@example.com" leaves "Open Readers"
    Then "fran-spots@example.com" is confirmed for "Open Mic"
    But "fran-spots@example.com" is no longer attending "Inner Circle"

  Scenario: A former member is not told when the huddl is cancelled
    Given "fran-spots@example.com" has RSVPed to "Chapter Night"
    And "wren-spots@example.com" has RSVPed to "Chapter Night"
    And the owner removes "fran-spots@example.com" from "Quiet Readers"
    When the owner cancels "Chapter Night"
    Then "wren-spots@example.com" is told that "Chapter Night" was cancelled
    But "fran-spots@example.com" is not told that "Chapter Night" was cancelled

  Scenario: A spot on a huddl that was already cancelled is kept
    Given "fran-spots@example.com" has RSVPed to "Chapter Night"
    And the owner cancels "Chapter Night"
    When the owner removes "fran-spots@example.com" from "Quiet Readers"
    Then "fran-spots@example.com" still has their RSVP to "Chapter Night"

  Scenario Outline: A former member is not told who went to an ended huddl
    Given the past huddl "First Chapter" exists in group "Quiet Readers" hosted by "owner-spots@example.com"
    And "fran-spots@example.com" attended "First Chapter"
    And "wren-spots@example.com" attended "First Chapter"
    And the owner removes "fran-spots@example.com" from "Quiet Readers"
    When "wren-spots@example.com" reads who is going to "First Chapter" through "<api>"
    Then the API names "Former Fran" among the people going
    When "fran-spots@example.com" reads who is going to "First Chapter" through "<api>"
    Then the API names nobody

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |

  Scenario Outline: Only current members can read attendance after a public group archives
    Given a public group "Open Readers" exists with owner "owner-spots@example.com"
    And "fran-spots@example.com" is a member of "Open Readers"
    And "wren-spots@example.com" is a member of "Open Readers"
    And the past huddl "First Reading" exists in group "Open Readers" hosted by "owner-spots@example.com"
    And "fran-spots@example.com" attended "First Reading"
    And "wren-spots@example.com" attended "First Reading"
    And "fran-spots@example.com" leaves "Open Readers"
    And "owner-spots@example.com" archived the group "Open Readers"
    When "wren-spots@example.com" reads who is going to "First Reading" through "<api>"
    Then the API names "Former Fran" among the people going
    When "fran-spots@example.com" reads who is going to "First Reading" through "<api>"
    Then the API names nobody

    Examples:
      | api      |
      | JSON:API |
      | GraphQL  |
