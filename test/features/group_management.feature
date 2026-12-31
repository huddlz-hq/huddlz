@async @database @conn
Feature: Group Management
  As a verified user or admin
  I want to create and manage groups
  So that I can organize huddlz and connect with others

  Background:
    Given the following users exist:
      | email                                | role     | display_name  |
      | admin+group-management@example.com   | admin    | Admin User    |
      | verified@example.com                 | verified | Verified User |
      | regular+group-management@example.com | regular  | Regular User  |

  Scenario: Creating a public group as a verified user
    Given I am signed in as "verified@example.com"
    When I visit "/groups/new"
    Then I should see "Create a group"
    When I fill in the following:
      | Group name  | Tech Enthusiasts        |
      | Description | A group for tech lovers |
    And I select "San Francisco, CA, USA" as the group city in "America/Los_Angeles"
    And I check "Public group"
    And I click "Create group"
    Then I should see "Your group is ready."
    And I should see "Tech Enthusiasts"
    And I should see "A group for tech lovers"

  Scenario: Creating a private group as an admin
    Given I am signed in as "admin+group-management@example.com"
    When I visit "/groups/new"
    When I fill in the following:
      | Group name  | Secret Society |
      | Description | Private group  |
    And I select "Saint Augustine, FL, USA" as the group city in "America/New_York"
    And I uncheck "Public group"
    Then I should see "Only people you invite can find and join this group"
    When I click "Create group"
    Then I should see "Your group is ready."
    And I should see "Secret Society"
    And I should see "Private"

  Scenario: Regular users can create groups
    Given I am signed in as "regular+group-management@example.com"
    When I visit "/groups/new"
    Then I should see "Create a group"

  Scenario: Viewing a public group as a visitor
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    When I visit the group page for "Management Book Club"
    Then I should see "Management Book Club"
    And the group member count should be 1

  Scenario: Cannot view private group as non-member
    Given a private group "VIP Club" exists with owner "admin+group-management@example.com"
    And I am signed in as "regular+group-management@example.com"
    When I try to visit the group page for "VIP Club"
    Then I should see the branded not found recovery page

  Scenario: Owner can edit group details
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "verified@example.com"
    When I visit the group page for "Management Book Club"
    And I click "Edit group"
    Then I should see "Edit group"
    When I fill in the following:
      | Group name  | Updated Management Book Club |
      | Description | Updated description                |
    And I select "Austin, TX, USA" as the group city in "America/Chicago"
    And I click "Save changes"
    Then I should see "Group updated."
    And I should see "Updated Management Book Club"

  Scenario: Owner understands making a public group private
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "verified@example.com"
    When I visit the edit page for "Management Book Club"
    Then I should see "Current visibility"
    And I should see "Public"
    When I uncheck "Public group"
    Then I should see "Private group"
    And I should see "Access is limited to current members and platform admins"
    And I should see "all existing huddlz will leave public discovery"
    And I should see "Current members keep their memberships"
    When I click "Save changes"
    Then I should see "Visibility is now private"

  Scenario: Owner understands making a private group public
    Given a private group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "verified@example.com"
    When I visit the edit page for "Management Book Club"
    Then I should see "Current visibility"
    And I should see "Private"
    When I check "Public group"
    Then I should see "Public group"
    And I should see "Anyone can find and join this group"
    And I should see "otherwise-public huddlz will become discoverable again"
    When I click "Save changes"
    Then I should see "Visibility is now public"

  Scenario: Non-owner cannot edit group
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "regular+group-management@example.com"
    When I visit the edit page for "Management Book Club"
    Then I should see "You don't have permission to edit this group"

  Scenario: Member confirms before leaving a group
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And "regular+group-management@example.com" is a member of "Management Book Club"
    And I am signed in as "regular+group-management@example.com"
    When I visit the group page for "Management Book Club"
    Then the group member count should be 2
    When I click "Leave group"
    Then I should see the leave dialog for "Management Book Club"
    When I click "Cancel"
    Then the "Leave group" button should be visible
    When I click "Leave group"
    And I click "Yes, leave group"
    Then the "Leave group" button should not be visible
    And the "Join group" button should be visible
    And the group member count should be 1
    When I visit "/groups"
    Then I should not see "Management Book Club"

  Scenario: Group name is required
    Given I am signed in as "verified@example.com"
    When I visit "/groups/new"
    And I click "Create group"
    Then I should see an error on the "Group name" field

  Scenario: A group name needs something an address can be made from
    Given I am signed in as "verified@example.com"
    When I visit "/groups/new"
    And I fill in the following:
      | Group name  | 🔥🔥🔥                  |
      | Description | A community for campers |
    And I select "San Francisco, CA, USA" as the group city in "America/Los_Angeles"
    And I click "Create group"
    Then I should not see "Your group is ready."
    And I should see "Must include a letter or number"

  Scenario: An owner cannot give a group an overlong address
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "verified@example.com"
    When I visit the edit page for "Management Book Club"
    And I change the group address to one of 256 characters
    And I click "Save changes"
    Then I should not see "Group updated."
    And I should see "Must be at most 255 characters"

  Scenario: Creating a group requires a description
    Given I am signed in as "verified@example.com"
    When I visit "/groups/new"
    And I fill in the following:
      | Group name | Description Required Club |
    And I select "San Francisco, CA, USA" as the group city in "America/Los_Angeles"
    And I click "Create group"
    Then I should not see "Your group is ready."
    And the group description should show a required error

  Scenario: Whitespace does not count as a group description
    Given I am signed in as "verified@example.com"
    When I visit "/groups/new"
    And I fill in the following:
      | Group name | Whitespace Description Club |
    And I fill the group description with "whitespace-only" text
    And I select "San Francisco, CA, USA" as the group city in "America/Los_Angeles"
    And I click "Create group"
    Then the group description should show a required error
    When I fill in the following:
      | Description | A community for local readers |
    And I click "Create group"
    Then I should see "Your group is ready."
    And I should see "A community for local readers"

  Scenario Outline: An owner cannot clear the group description
    Given a public group "Management Book Club" exists with owner "verified@example.com"
    And I am signed in as "verified@example.com"
    When I visit the edit page for "Management Book Club"
    And I fill the group description with "<description>" text
    And I click "Save changes"
    Then the group description should show a required error
    When I visit the group page for "Management Book Club"
    Then I should see "Management Book Club description"

    Examples:
      | description     |
      | empty           |
      | whitespace-only |
