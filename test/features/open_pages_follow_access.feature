@async @database @conn @open_page_access
Feature: Open pages follow a person's current access
  As someone responsible for an account, a group or the platform
  I want a change of access to reach the pages a person already has open
  So that access taken away stops working at once, without waiting for a reload

  Background:
    Given the following users exist:
      | email                     | role  | display_name   |
      | admin-opa@example.com     | admin | Admin Ada      |
      | second-opa@example.com    | admin | Admin Sol      |
      | owner-opa@example.com     | user  | Owner Olive    |
      | organizer-opa@example.com | user  | Organizer Omar |
      | member-opa@example.com    | user  | Member Maya    |
    And a public group "Open Page Elixir" exists with owner "owner-opa@example.com"

  Scenario: An administrator who loses the role is turned away from an open admin page
    Given I am signed in as "admin-opa@example.com"
    And I visit "/admin/users"
    When the admin "second-opa@example.com" updates "admin-opa@example.com" to role "user"
    Then the page I have open says "You don't have access to the admin area."
    And the page I have open no longer lists "Member Maya"

  Scenario: Someone made an administrator is offered the admin area on an open page
    Given I am signed in as "member-opa@example.com"
    And I visit "/profile"
    When the admin "admin-opa@example.com" updates "member-opa@example.com" to role "admin"
    Then the page I have open offers the admin area
    And the page I have open is still my profile

  Scenario: Changing a password signs out the pages open on other devices
    Given the user "member-opa@example.com" has password "Password123!"
    And "member-opa@example.com" is signed in on another device
    And I am signed in as "member-opa@example.com"
    When I go to my profile page
    And I fill in the password form with:
      | current_password      | Password123!    |
      | password              | NewPassword456! |
      | password_confirmation | NewPassword456! |
    And I submit the password form
    Then I should see "Password changed."
    And the page open on the other device asks them to sign in

  Scenario: Resetting a password signs out the pages already open
    Given the user "member-opa@example.com" has password "Password123!"
    And "member-opa@example.com" is signed in on another device
    When "member-opa@example.com" resets their password to "NewPassword456!"
    Then the page open on the other device asks them to sign in

  Scenario: An organizer made a member is turned away from an open huddl form
    Given "organizer-opa@example.com" is an organizer of "Open Page Elixir"
    And I am signed in as "organizer-opa@example.com"
    And I have the new huddl form for "Open Page Elixir" open
    When the owner demotes me in "Open Page Elixir" in another session
    Then the page I have open says "You don't have permission to create huddlz for this group"

  Scenario: An organizer made a member is turned away from the open address book
    Given "organizer-opa@example.com" is an organizer of "Open Page Elixir"
    And "Open Page Elixir" has the saved location "Back Room" at "1 Hidden Lane, Austin, TX"
    And I am signed in as "organizer-opa@example.com"
    And I have the saved locations of "Open Page Elixir" open
    When the owner demotes me in "Open Page Elixir" in another session
    Then the page I have open says "You don't have permission to manage locations for this group"
    And the page I have open no longer lists "1 Hidden Lane"

  Scenario: What I am writing for one group stays when I am removed from another
    Given a public group "Open Page Hikers" exists with owner "owner-opa@example.com"
    And "organizer-opa@example.com" is an organizer of "Open Page Elixir"
    And "organizer-opa@example.com" is a member of "Open Page Hikers"
    And I am signed in as "organizer-opa@example.com"
    And I have the new huddl form for "Open Page Elixir" open
    When I start a huddl called "Spring picnic"
    And the owner removes me from "Open Page Hikers" in another session
    Then the huddl I am writing is still called "Spring picnic"

  Scenario: What I am changing about myself stays when I am removed from a group
    Given "member-opa@example.com" is a member of "Open Page Elixir"
    And I am signed in as "member-opa@example.com"
    And I visit "/profile"
    When I start changing my display name to "Maya of the Hills"
    And the owner removes me from "Open Page Elixir" in another session
    Then the display name I am changing is still "Maya of the Hills"
