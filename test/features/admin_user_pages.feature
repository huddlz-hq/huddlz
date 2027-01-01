@async @database @conn
Feature: Administrators page through everyone with an account
  As an administrator
  I want the accounts a page at a time
  So that the list opens quickly however many people join

  Background:
    Given the following users exist:
      | email                | role  | display_name |
      | admin880@example.com | admin | Admin Alex   |
    And I am signed in as "admin880@example.com"

  Scenario: Accounts come a page at a time, administrators first
    Given 60 people named "Person" have accounts
    When I visit "/admin/users"
    Then "Admin Alex" is listed under "Administrators"
    And "Person 01" is listed under "People"
    And "Person 60" is not listed among the accounts
    When I click "Next"
    Then "Person 60" is listed under "People"
    And "Person 01" is not listed among the accounts

  Scenario: Searching finds people by name or email, whatever page they are on
    Given 60 people named "Person" have accounts
    When I visit "/admin/users"
    And I fill in "Search by name or email" with "person 60"
    And I click "Search"
    Then "Person 60" is listed under "People"
    And "Person 01" is not listed among the accounts
    When I fill in "Search by name or email" with "PERSON59@"
    And I click "Search"
    Then "Person 59" is listed under "People"
    And "Person 60" is not listed among the accounts

  Scenario: Suspended accounts come a page at a time, most recent first
    Given 60 people named "Spammer" were suspended one after another
    When I visit "/admin/users?scope=suspended"
    Then "Spammer 60" is listed under "Suspended"
    And "Spammer 01" is not listed among the accounts
    When I click "Next"
    Then "Spammer 01" is listed under "Suspended"
    And "Spammer 60" is not listed among the accounts
