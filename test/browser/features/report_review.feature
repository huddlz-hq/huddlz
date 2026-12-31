@report_review_browser
Feature: Staff review controls remain usable across screen sizes
  Scenario: Review reports and accounts on desktop
    Given I am reviewing a reported account in a browser
    Then the report review controls stay together
    When I handle and reopen the report
    Then the reopened report is ready for review
    When I review the suspended account in Users
    Then the account review controls stay together

  @mobile
  Scenario: Review reports and accounts on a phone
    Given I am reviewing a reported account in a browser
    Then the report review controls stay together
    When I handle and reopen the report
    Then the reopened report is ready for review
    When I review the suspended account in Users
    Then the account review controls stay together

  @mobile
  Scenario: The news of a report leads to it on a phone
    Given members have reported six accounts, and the first one six more times
    When I open the news of the first report in my browser
    Then that report is open in front of me

  @mobile
  Scenario: Going from one person to the next on a phone
    Given members have reported six accounts, and the first one six more times
    When I review the first account and then the next one in my browser
    Then the next one's name and what to do about it are in view
