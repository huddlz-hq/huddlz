@async @database @conn @organizer_permissions
Feature: Organizer action permissions
  The organizer workspace offers actions permitted for the current person.

  Background:
    Given the following users exist:
      | email                 | role | display_name    |
      | owner314@example.com  | user | Owner Olive     |
      | helper314@example.com | user | Organizer Oscar |
      | admin314@example.com  | admin | Admin Alex     |
      | member314@example.com | user | Member Maya    |
    And a public group "Organizer Permissions" exists with owner "owner314@example.com"
    And "helper314@example.com" is an organizer of "Organizer Permissions"

  Scenario: An organizer is not offered owner-only group settings
    Given I am signed in as "helper314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    Then the group settings should not be offered

  Scenario Outline: Authorized people can open the group editor
    Given I am signed in as "<email>"
    When I open the organizer roster for "Organizer Permissions"
    And I click link "Group settings"
    And I click link "Edit group details"
    Then I should see "Edit group"
    And the "Save changes" button should be visible

    Examples:
      | email                |
      | owner314@example.com |

  Scenario: An administrator who does not organize the group cannot open the workspace
    Given I am signed in as "admin314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    Then I should see "That group doesn't exist, or you don't organize it."
    And the group settings should not be offered

  Scenario: A member cannot open the workspace directly
    Given "member314@example.com" is a member of "Organizer Permissions"
    And I am signed in as "member314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    Then I should see "That group doesn't exist, or you don't organize it."
    And the group settings should not be offered

  Scenario: A signed-out visitor must sign in to open the workspace
    When I open the organizer roster for "Organizer Permissions"
    Then the "Sign in" button should be visible

  Scenario: Demotion removes a mounted organizer workspace
    Given I am signed in as "helper314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    And the owner demotes me in "Organizer Permissions" in another session
    Then the organizer roster should be inaccessible

  Scenario: Leaving in another session removes a mounted organizer workspace
    Given I am signed in as "helper314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    And I leave "Organizer Permissions" in another session
    Then the organizer roster should be inaccessible

  Scenario: An organizer cannot revoke an owner-issued organizer invitation
    Given a private group "Private Permissions" exists with owner "owner314@example.com"
    And "helper314@example.com" is an organizer of "Private Permissions"
    And "member314@example.com" has an organizer invitation to "Private Permissions"
    And I am signed in as "helper314@example.com"
    When I open the organizer roster for "Private Permissions"
    Then I should see "Awaiting response"
    And the "Revoke" button should not be visible

  Scenario: Ownership loss closes an unauthorized pending confirmation
    Given "member314@example.com" is a member of "Organizer Permissions"
    And I am signed in as "owner314@example.com"
    When I open the organizer roster for "Organizer Permissions"
    Then the group settings should be offered
    When I open the promotion confirmation for "Member Maya"
    And the owner transfers "Organizer Permissions" to "helper314@example.com" in another session
    Then the membership action confirmation should be closed
    And the group settings should not be offered

  Scenario: Ownership loss removes organizer invitation controls from an open roster
    Given a private group "Invitation Transfer" exists with owner "owner314@example.com"
    And "helper314@example.com" is an organizer of "Invitation Transfer"
    And "member314@example.com" has an organizer invitation to "Invitation Transfer"
    And I am signed in as "owner314@example.com"
    When I open the organizer roster for "Invitation Transfer"
    Then the "Revoke" button should be visible
    When the owner transfers "Invitation Transfer" to "helper314@example.com" in another session
    Then the "Revoke" button should not be visible

  Scenario: Ownership gain reveals organizer invitation controls in an open roster
    Given a private group "Invitation Transfer" exists with owner "owner314@example.com"
    And "helper314@example.com" is an organizer of "Invitation Transfer"
    And "member314@example.com" has an organizer invitation to "Invitation Transfer"
    And I am signed in as "helper314@example.com"
    When I open the organizer roster for "Invitation Transfer"
    Then the "Revoke" button should not be visible
    When the owner transfers "Invitation Transfer" to "helper314@example.com" in another session
    Then the "Revoke" button should be visible
