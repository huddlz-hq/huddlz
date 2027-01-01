@async @database @conn @outside
Feature: Outside
  As someone curious about a town
  I want to see where people there have really met, and what is next
  So that I can find a huddl worth walking to

  Background:
    Given the following users exist:
      | email               | role     | display_name |
      | nora@example.com    | verified | Nora         |
      | sam@example.com     | verified | Sam          |
      | admin@example.com   | admin    | Ada          |
    And a public group "First Coast Coders" meets around St. Augustine

  Scenario: A visitor sees what is coming up and what has been
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days |
      | Morning Cowork  | Pour Mike's, County Road 210         | 3              |
      | Evening Talks   | DOS Coffee & Wine, San Marco Avenue  | -12            |
      | Movie Night     | Boat Drinks over two lines           | -5             |
    When I open Outside
    Then "Morning Cowork" is listed as coming up at "Pour Mike's, County Road 210"
    And "Evening Talks" is listed as over at "DOS Coffee & Wine, St. Augustine"
    And "Movie Night" is listed as over at "Boat Drinks, St. Augustine"
    When I click link "Morning Cowork"
    Then I should see "Morning Cowork" as the page heading

  Scenario: Only what anyone can open is on the map
    Given these huddlz of "First Coast Coders":
      | title           | where                                | starts in days | kept to |
      | Open House      | DOS Coffee & Wine, San Marco Avenue  | 2              | anyone  |
      | Members Dinner  | DOS Coffee & Wine, San Marco Avenue  | 2              | members |
      | Called Off      | DOS Coffee & Wine, San Marco Avenue  | 2              | nobody  |
      | Still a Draft   | DOS Coffee & Wine, San Marco Avenue  | 2              | drafts  |
      | Far Away Hike   | Marfa                                | 2              | anyone  |
    And I am signed in as the owner of "First Coast Coders"
    When I open Outside
    Then "Open House" is listed as coming up at "DOS Coffee & Wine, St. Augustine"
    And I should not see "Members Dinner"
    And I should not see "Called Off"
    And I should not see "Still a Draft"
    And I should not see "Far Away Hike"

  Scenario: An online huddl has no spot in town
    Given "First Coast Coders" has an online huddl titled "Remote Standup"
    When I open Outside
    Then I should see "Nothing is coming up around here yet."
    And I should not see "Remote Standup"

  Scenario: A place with nothing coming up says so
    When I open Outside
    Then I should see "Nothing is coming up around here yet."

  Scenario: Someone signed in finds it in the side menu and says what they think
    Given I am signed in as "nora@example.com"
    When I visit "/discover"
    And I click "Outside" in the sidebar
    And I say I like Outside
    And I say I would change "Let me see my friends walking around"
    Then I should see "Thanks. We read every one of these."
    When I open Outside
    And I change my mind about liking Outside
    Then an administrator sees that Outside has 0 people who like it and 1 who does not
    And the administrator reads "Let me see my friends walking around" from "Nora"

  Scenario: A visitor is pointed to an email instead
    When I open Outside
    Then I can email support about Outside

  Scenario: Only administrators read what people said
    Given "nora@example.com" would change "More benches" about Outside
    And I am signed in as "sam@example.com"
    Then I cannot open what people said about Outside
