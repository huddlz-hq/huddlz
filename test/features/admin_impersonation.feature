@async @database @conn @admin_impersonation
Feature: Administrators troubleshoot as a user instead of editing as one
  As an administrator
  I want to see huddlz as a particular person sees it
  So that I can troubleshoot without holding editing rights over every group

  Background:
    Given the following users exist:
      | email                 | role  | display_name |
      | admin554@example.com  | admin | Admin Alex   |
      | other554@example.com  | admin | Admin Avery  |
      | owner554@example.com  | user  | Owner Olive  |
      | member554@example.com | user  | Member Maya  |
    And a public group "Impersonation Portland Elixir" exists with owner "owner554@example.com"
    And "member554@example.com" is a member of "Impersonation Portland Elixir"

  Scenario: An administrator cannot edit a group they do not organize
    Given I am signed in as "admin554@example.com"
    When I visit "/groups/impersonation-portland-elixir/edit"
    Then I am told I cannot edit "Impersonation Portland Elixir"
    And "admin554@example.com" cannot rename "Impersonation Portland Elixir" through the API

  Scenario: An administrator who organizes a group keeps that role
    Given "admin554@example.com" is an organizer of "Impersonation Portland Elixir"
    And I am signed in as "admin554@example.com"
    When I visit "/groups/impersonation-portland-elixir/huddlz/new"
    Then I am offered to schedule a huddl
    And "admin554@example.com" cannot transfer ownership of "Impersonation Portland Elixir"

  Scenario: An administrator views huddlz as a member
    Given I am signed in as "admin554@example.com"
    When I visit "/admin/users"
    And I choose to view as "member554@example.com"
    Then every page says I am viewing as "Member Maya"
    And the sidebar shows me as "Member Maya"
    When I visit "/admin"
    Then I should see "You don't have access to the admin area."

  Scenario: The impersonated session has only the member's rights
    Given I am viewing huddlz as "member554@example.com"
    When I visit "/groups/impersonation-portland-elixir/edit"
    Then I am told I cannot edit "Impersonation Portland Elixir"

  Scenario: Viewing as a member grants access only in that browser session
    Given I am viewing huddlz as "member554@example.com"
    Then my viewing credential is refused by the APIs and agent tools
    And the sidebar shows me as "Member Maya"

  Scenario: Stopping returns the administrator to their own session
    Given I am viewing huddlz as "member554@example.com"
    When I stop viewing as "Member Maya"
    Then the sidebar shows me as "Admin Alex"
    And I am on the users page
    And no page says I am viewing as "Member Maya"

  Scenario: Only administrators can start viewing as someone
    Given I am signed in as "owner554@example.com"
    When I try to view as "member554@example.com"
    Then I should see "You don't have access to the admin area."

  Scenario: Administrators cannot be viewed as
    Given I am signed in as "admin554@example.com"
    When I visit "/admin/users"
    Then I am not offered to view as "other554@example.com"
    But I am offered to view as "owner554@example.com"

  Scenario: Start, stop and what happened in between are on record
    Given the in-person huddl "Kickoff" in "Impersonation Portland Elixir" is upcoming with 0 RSVPs
    And I am viewing huddlz as "member554@example.com"
    When I RSVP to "Kickoff"
    And I stop viewing as "Member Maya"
    Then the record shows "admin554@example.com" viewed as "member554@example.com" and stopped
    And the RSVP by "member554@example.com" to "Kickoff" is attributed to that viewing

  @admin_private_visibility
  Scenario: Private visibility follows the impersonated member and ends on stop
    Given "Impersonation Portland Elixir" is private for impersonation troubleshooting
    And the in-person huddl "Private planning" in "Impersonation Portland Elixir" is upcoming with 0 RSVPs
    And I am signed in as "admin554@example.com"
    Then I cannot discover the private group "Impersonation Portland Elixir"
    And I cannot open the private huddl "Private planning"
    When I visit "/admin/users"
    And I choose to view as "member554@example.com"
    And I visit "/groups/impersonation-portland-elixir"
    Then I should see "Impersonation Portland Elixir"
    And I should see "Private planning"
    When I stop viewing as "Member Maya"
    Then I cannot discover the private group "Impersonation Portland Elixir"
    And I cannot open the private huddl "Private planning"

  @impersonation_edit_audit
  Scenario: An impersonated owner's edit records both identities and the change
    Given I am viewing huddlz as "owner554@example.com"
    When I rename "Impersonation Portland Elixir" to "Impersonation Portland Elixir Updated"
    Then the group edit to "Impersonation Portland Elixir Updated" records both impersonation identities

  @impersonation_profile
  Scenario: Personal profile changes keep impersonation active
    Given I am viewing huddlz as "member554@example.com"
    When I visit "/profile"
    And I fill in "Display name" with "Maya Updated"
    And I click "Save changes"
    Then I should see "Display name updated successfully"
    And every page says I am viewing as "Maya Updated"
    When I stop viewing as "Maya Updated"
    Then I am on the users page

  Scenario: An administrator viewing as someone cannot create an API key for them
    Given I am viewing huddlz as "member554@example.com"
    When I visit "/profile/api-keys"
    Then I should see "Keys can't be created while viewing as someone else"
    And I am not offered to create an API key
    When I visit "/help/agents"
    Then I am not offered to create an API key

  Scenario: A viewing that ended elsewhere leaves nobody signed in
    Given I am viewing huddlz as "member554@example.com"
    When that viewing is ended without my browser
    And I visit "/profile/api-keys"
    Then I am asked to sign in
    When I visit "/agenda"
    Then I am asked to sign in

  Scenario: A viewing left open lasts at most a day
    Given I am viewing huddlz as "member554@example.com"
    When I come back to that viewing 23 hours later
    Then the sidebar shows me as "Member Maya"
    When I come back to that viewing 25 hours later
    Then I am asked to sign in

  @viewing_personal_actions
  Scenario: Reports and blocks belong to the person viewing their own account
    Given I am viewing huddlz as "member554@example.com"
    When I visit "/groups/impersonation-portland-elixir"
    Then I should see "Only the account holder can report or block people."
    And I should not see "Report account"

  @viewing_credentials
  Scenario: A member's sign-in settings belong to them
    Given I am viewing huddlz as "member554@example.com"
    When I visit "/profile"
    Then I should see "Only the account holder can change sign-in settings."
    And I should not see "Set password"
    And I should not see "Change email"

  @viewing_demotion
  Scenario: Losing administrator access ends a viewing on the open page
    Given I am viewing huddlz as "member554@example.com"
    And I visit "/profile"
    When the admin "other554@example.com" updates "admin554@example.com" to role "user"
    Then the page I have open says "Sign in"
    And the record shows "admin554@example.com" viewed as "member554@example.com" and stopped
