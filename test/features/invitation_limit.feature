# Keep serial: the scenarios turn rate limits on for the whole app.
@database @conn @invitation_limit
Feature: Daily invitation limit
  As someone who gets an invitation by email
  I want one person to be able to send only so many a day
  So that an invitation is worth opening

  Background:
    Given invitations are limited per day
    And the following users exist:
      | email                         | role | display_name |
      | olive+inv-limit@example.com   | user | Owner Olive  |
      | otto+inv-limit@example.com    | user | Owner Otto   |
      | wren+inv-limit@example.com    | user | Wren         |
    And a private group "Quiet Makers" exists with owner "olive+inv-limit@example.com"
    And a private group "Night Bakers" exists with owner "otto+inv-limit@example.com"

  Scenario: An organizer reaches the limit for the day
    Given "olive+inv-limit@example.com" has one invitation left today for "Quiet Makers"
    And I am signed in as "olive+inv-limit@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "last-one@example.com"
    Then I should see "Invitation sent to last-one@example.com."
    When I submit a member invitation for "too-many@example.com"
    Then I should see "You can invite or add 30 people a day. Try again tomorrow."
    And no invitation should reach "too-many@example.com"
    Given I am signed in as "otto+inv-limit@example.com"
    When I open the member workspace for "Night Bakers"
    And I submit a member invitation for "first-one@example.com"
    Then I should see "Invitation sent to first-one@example.com."

  Scenario: Adding people counts toward the same limit, whatever the group
    Given a private group "Early Risers" exists with owner "olive+inv-limit@example.com"
    And "olive+inv-limit@example.com" has one invitation left today for "Quiet Makers"
    And I am signed in as "olive+inv-limit@example.com"
    When I add "otto+inv-limit@example.com" to "Quiet Makers"
    And I open the member workspace for "Early Risers"
    And I submit a member invitation for "too-many@example.com"
    Then I should see "You can invite or add 30 people a day. Try again tomorrow."
    And I can't add "wren+inv-limit@example.com" to "Quiet Makers" today

  Scenario: An invitation that didn't go out doesn't count
    Given "olive+inv-limit@example.com" has one invitation left today for "Quiet Makers"
    And I am signed in as "olive+inv-limit@example.com"
    When I open the member workspace for "Quiet Makers"
    And I submit a member invitation for "guest-1+inv-limit@example.com"
    Then I should see "already has a pending invitation"
    When I submit a member invitation for "last-one@example.com"
    Then I should see "Invitation sent to last-one@example.com."
