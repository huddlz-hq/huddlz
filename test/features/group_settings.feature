@async @database @conn @group_settings
Feature: Group settings
  Everything about a group that is its owner's to change is on one page, apart
  from the member roster.

  Background:
    Given the following users exist:
      | email              | role | display_name |
      | owner@example.com  | user | Owner        |
      | member@example.com | user | Successor    |
    And a public group "Council" exists with owner "owner@example.com"
    And I am signed in as "owner@example.com"

  Scenario: The owner changes the group and its ownership on one page
    Given "member@example.com" is a member of "Council"
    When I visit "/organize/council/members"
    Then I should not see "Transfer group ownership"
    And I should not see "Transfer ownership"
    When I click "Group settings"
    Then I can change the group's details, cover image and visibility
    And I can transfer the group or archive it

  Scenario: The group's own page leads to the same settings
    When I visit "/groups/council"
    And I click "Group settings"
    Then I can change the group's details, cover image and visibility

  Scenario: The address the group editor used to have leads to the settings
    When I visit "/groups/council/edit"
    Then I can change the group's details, cover image and visibility

  Scenario: A group without members has nobody to transfer to
    When I visit "/organize/council/settings"
    Then I should see "Add a member before transferring ownership"

  Scenario: Someone who joins while the settings are open can become the owner
    When I visit "/organize/council/settings"
    And I fill in "Description" with "We meet on Tuesdays"
    And "member@example.com" joins "Council"
    Then "Successor" can be chosen as the new owner
    And "Description" still says "We meet on Tuesdays"

  Scenario: Someone who leaves can no longer become the owner
    Given "member@example.com" is a member of "Council"
    When I visit "/organize/council/settings"
    And I select "Successor" from "New owner"
    And I click "Transfer group ownership"
    Then I should see "Transfer ownership to Successor?"
    When "member@example.com" leaves "Council"
    Then I am no longer asked to transfer ownership to "Successor"
    And I should see "Add a member before transferring ownership"

  Scenario: Transfer keeps the former owner in the organizer workspace
    Given "member@example.com" is a member of "Council"
    When I visit "/organize/council/settings"
    And I select "Successor" from "New owner"
    And I click "Transfer group ownership"
    Then I should see "The selected member becomes the owner of Council"
    And I should see "You will become an organizer"
    And I should see "cannot reverse this transfer without the new owner’s cooperation"
    When I fill in "Type Council to confirm" with "Council"
    And I click "Transfer ownership"
    Then I should see "Ownership transferred to Successor"
    And I should not see "Group settings"
    When I click "Members"
    Then I should see "Successor"
    And I should not see "Transfer group ownership"

  Scenario: An archived group can be restored or transferred, and not changed
    Given "member@example.com" is a member of "Council"
    And "Council" has been archived
    When I visit "/organize/council/settings"
    Then I should see "This group is archived"
    And I should see "Restore group"
    And I should see "Transfer group ownership"
    And I should not see "Save changes"
    And I should not see "Archive this group"
