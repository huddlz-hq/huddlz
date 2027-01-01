@async @database @conn @live_admin
Feature: The admin pages keep up while they are open
  As an administrator with an admin page open
  I want reports and accounts to appear as they come in
  So that nobody waits for me to reload

  Background:
    Given the following users exist:
      | email                    | role  | display_name |
      | admin-live@example.com   | admin | Admin Alex   |
      | second-live@example.com  | admin | Admin Sam    |
      | spam-live@example.com    | user  | Crypto Kings |
      | member-live@example.com  | user  | Member Maya  |
      | another-live@example.com | user  | Another Ann  |
    And a public group "Coin Collectors" exists with owner "spam-live@example.com"
    And "member-live@example.com" is a member of "Coin Collectors"
    And "another-live@example.com" is a member of "Coin Collectors"
    And I am signed in as "admin-live@example.com"

  Scenario: A report appears as it is sent and goes once someone else handles it
    Given I visit "/admin/reports"
    And I should not see "Crypto Kings"
    When "member-live@example.com" has reported "spam-live@example.com" for "spam"
    Then the page I have open says "Crypto Kings"
    When "second-live@example.com" handles the reports about "spam-live@example.com"
    Then the page I have open no longer lists "Crypto Kings"

  Scenario: A report that has just come in can be handled right away
    Given I visit "/admin/reports"
    When "member-live@example.com" has reported "spam-live@example.com" for "spam"
    Then the page I have open says "Crypto Kings"
    When I choose "Mark handled" from the menu for "Crypto Kings"
    And I visit "/admin/reports"
    Then I should not see "Crypto Kings"

  Scenario: A report that comes in joins the ones I am reading
    Given "member-live@example.com" has reported "spam-live@example.com" for "spam" saying "Sells coins"
    And I visit "/admin/reports"
    When I click "Review"
    Then I should see "Sells coins"
    When "another-live@example.com" has reported "spam-live@example.com" for "spam" saying "Sells more coins"
    Then the page I have open says "Sells more coins"
    When I click "Mark handled" in the review card
    And I visit "/admin/reports"
    Then I should not see "Crypto Kings"

  Scenario: A new report about someone whose others were handled meanwhile can be handled too
    Given "member-live@example.com" has reported "spam-live@example.com" for "spam" saying "Sells coins"
    And I visit "/admin/reports"
    And I click "Review"
    When "second-live@example.com" handles the reports about "spam-live@example.com"
    Then the page I have open no longer lists "Crypto Kings"
    When "another-live@example.com" has reported "spam-live@example.com" for "spam" saying "Sells more coins"
    Then the page I have open says "Crypto Kings"
    When I choose "Mark handled" from the menu for "Crypto Kings"
    And I visit "/admin/reports"
    Then I should not see "Crypto Kings"

  Scenario: The list of accounts follows sign-ups and suspensions
    Given I visit "/admin/users"
    And I should see "Crypto Kings"
    When someone called "Newcomer Nell" signs up
    Then the page I have open says "Newcomer Nell"
    When "second-live@example.com" suspends "spam-live@example.com" for "Spam"
    Then the page I have open no longer lists "Crypto Kings"

  Scenario: The suspension I am reviewing is the one that stands
    Given "second-live@example.com" suspends "spam-live@example.com" for "Selling coins"
    And I visit "/admin/users?scope=suspended"
    And I click "Review"
    When "second-live@example.com" restores "spam-live@example.com"
    And "second-live@example.com" suspends "spam-live@example.com" for "Fake tickets"
    Then the page I have open says "Fake tickets"
    And the page I have open no longer lists "Selling coins"

  Scenario: The reason I am writing stays when news comes in
    Given I visit "/admin/users"
    When I choose "Suspend account" from the menu for "Crypto Kings"
    And I fill in "Reason" with "Selling coins in every chat"
    And someone called "Newcomer Nell" signs up
    Then the page I have open says "Newcomer Nell"
    And I should see "Selling coins in every chat"

  Scenario: The overview counts people as they sign up
    Given I visit "/admin"
    And the platform "People" figure shows "5"
    When someone signs up and confirms their address
    Then the platform "People" figure shows "6"
