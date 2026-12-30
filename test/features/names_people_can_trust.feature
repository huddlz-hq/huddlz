@async @database @conn @trusted_names
Feature: Names people can trust
  As someone who sees a name in an email or on a page
  I want it to say who somebody is or what a group is about
  So that an advert or a stranger can't pass for something else

  Background:
    Given the following users exist:
      | email                       | role | display_name |
      | olive+names@example.com     | user | Owner Olive  |
    And a public group "Harbor Makers" exists with owner "olive+names@example.com"
    And I am signed in as "olive+names@example.com"

  Scenario: A new group needs a name without a web address
    When I visit "/groups/new"
    And I fill in the following:
      | Group name  | Win at example.com |
      | Description | Come and see       |
    And I select "San Francisco, CA, USA" as the group city in "America/Los_Angeles"
    And I click "Create group"
    Then I should see "Leave links and web addresses out of the name."
    When I fill in "Group name" with "Bay Area ASP.NET"
    And I click "Create group"
    Then I should see "Group created successfully"

  Scenario: A group can't be renamed to look like huddlz staff
    When I visit the group page for "Harbor Makers"
    And I click "Edit Group"
    And I fill in "Group Name" with "huddlz Billing Team"
    And I click "Save Changes"
    Then I should see "Choose a name that doesn't look like it comes from huddlz or its staff."
    When I fill in "Group Name" with "Harbor Grief Support"
    And I click "Save Changes"
    Then I should see "Group updated successfully"

  Scenario: A person can't call themselves huddlz staff
    Given I am on my profile page
    When I fill in "Display name" with "huddlz Support"
    And I click the "Save changes" button
    Then I should see "Choose a name that doesn't look like it comes from huddlz or its staff."
    When I fill in "Display name" with "Olive from Harbor"
    And I click the "Save changes" button
    Then I should see "Display name updated successfully"

  Scenario: A huddl needs a title without a web address
    When I visit the "Harbor Makers" group page
    And I click "Create Huddl"
    And I fill in the huddl form with:
      | Field             | Value                     |
      | Title             | Claim it at www.prize.com |
      | Description       | Bring your own tools      |
      | Start Date & Time | tomorrow at 6:00 PM       |
      | End Date & Time   | tomorrow at 8:00 PM       |
      | Huddl Type        | In-Person                 |
      | Physical Location | 123 Main St, Tech City    |
    And I submit the form
    Then I should see "Leave links and web addresses out of the title."
    And I should not see "Huddl created successfully!"
